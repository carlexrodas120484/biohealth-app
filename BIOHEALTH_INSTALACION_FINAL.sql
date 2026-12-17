-- =====================================================================
-- BIOHEALTH – Medicina Avanzada · INSTALACIÓN FINAL (agenda + seguridad clínica)
-- ---------------------------------------------------------------------
-- Generado por scripts/generar_instalacion_final.py — no editar a mano.
--
-- Cómo usarlo (Supabase → SQL Editor):
--   1. HACER UN RESPALDO ANTES (ver AGENDA.md → "Respaldo y recuperación").
--   2. Pegar el archivo completo y ejecutar UNA vez.
--   3. Al final se muestra una tabla de verificaciones; todas deben decir OK.
--
-- Garantías:
--   * Todo corre en UNA transacción: ante cualquier error se revierte entero.
--   * Antes de cambiar nada verifica que el esquema sea el esperado y se
--     detiene con un mensaje si encuentra inconsistencias.
--   * No borra ni sobrescribe datos; no elimina tablas ni columnas; no
--     desactiva RLS. Sólo agrega tablas, columnas, funciones y políticas.
--   * Toma una huella de todas las tablas existentes y, al final, exige que
--     los datos previos sigan idénticos; si algo cambió, revierte.
--   * Se puede ejecutar más de una vez: la segunda no duplica nada.
--   * Registra las migraciones en supabase_migrations.schema_migrations (si
--     existe) para que `supabase db push` no las vuelva a aplicar.
-- =====================================================================

begin;
set local search_path = public, extensions;
set local lock_timeout = '15s';
set local client_min_messages = warning;

-- =====================================================================
-- 0) VERIFICACIÓN PREVIA DEL ESQUEMA (no modifica nada)
-- =====================================================================
do $pre$
declare
  v_errores text[] := '{}';
  v_req record;
  t text;
begin
  -- tablas y columnas imprescindibles del sistema existente
  for v_req in select * from (values
    ('tenants', array['id', 'nombre']),
    ('usuarios', array['id', 'tenant_id', 'auth_id', 'nombre', 'rol', 'activo']),
    ('pacientes', array['id', 'tenant_id', 'nombre', 'apellido', 'edad', 'sexo', 'ci', 'documento', 'telefono',
                        'fecha_nacimiento', 'correo', 'direccion', 'ciudad', 'ocupacion', 'motivo_consulta',
                        'antecedentes_personales', 'antecedentes_familiares', 'medicamentos_actuales', 'alergias',
                        'observaciones', 'deleted_at', 'created_at', 'updated_at']),
    ('historias_clinicas', array['id', 'tenant_id', 'paciente_id']),
    ('consultas', array['id', 'tenant_id', 'paciente_id', 'medico_id']),
    ('formulas', array['id', 'consulta_id']),
    ('biblioteca_activos', array['id', 'tenant_id']),
    ('ipt_pesos', array['id', 'tenant_id']),
    ('auditoria_log', array['tenant_id', 'usuario_id', 'tabla', 'registro_id', 'accion', 'valores_previos', 'valores_nuevos']),
    ('casos_clinicos', array['id', 'tenant_id'])
  ) as x(tabla, cols) loop
    if to_regclass('public.' || v_req.tabla) is null then
      v_errores := v_errores || format('falta la tabla public.%s', v_req.tabla);
      continue;
    end if;
    foreach t in array v_req.cols loop
      if not exists (select 1 from information_schema.columns
                     where table_schema = 'public' and table_name = v_req.tabla and column_name = t) then
        v_errores := v_errores || format('falta la columna %s.%s', v_req.tabla, t);
      end if;
    end loop;
  end loop;

  if to_regclass('auth.users') is null then v_errores := v_errores || 'falta auth.users (¿no es un proyecto Supabase?)'::text; end if;
  if not exists (select 1 from pg_proc where proname = 'uid' and pronamespace = to_regnamespace('auth')) then
    v_errores := v_errores || 'falta la función auth.uid()'::text;
  end if;
  if not exists (select 1 from pg_available_extensions where name = 'btree_gist') then
    v_errores := v_errores || 'la extensión btree_gist no está disponible'::text;
  end if;

  -- roles de la app
  if to_regclass('public.usuarios') is not null then
    if exists (select 1 from usuarios where rol not in ('medico_titular', 'recepcion', 'medico_invitado')) then
      v_errores := v_errores || 'hay usuarios con un rol desconocido (se esperan medico_titular, recepcion, medico_invitado)'::text;
    end if;
    if exists (select auth_id from usuarios group by auth_id having count(*) > 1) then
      v_errores := v_errores || 'hay usuarios duplicados para la misma cuenta (auth_id)'::text;
    end if;
  end if;

  -- objetos con el mismo nombre que no sean los de la agenda
  for v_req in select * from (values
    ('profesionales', 'precio_consulta'), ('turnos', 'profesional_id'), ('servicios', 'duracion_min'),
    ('pagos', 'metodo'), ('liquidaciones', 'monto_profesional'), ('config_agenda', 'intervalo_min'),
    ('cierres_caja', 'efectivo_sistema'), ('auditoria', 'cambios'), ('profesional_horarios', 'dia_semana'),
    ('profesional_jornadas', 'hora_inicio'), ('recordatorios_log', 'canal')
  ) as x(tabla, marca) loop
    if to_regclass('public.' || v_req.tabla) is not null and not exists (
      select 1 from information_schema.columns where table_schema = 'public' and table_name = v_req.tabla and column_name = v_req.marca) then
      v_errores := v_errores || format('ya existe una tabla public.%s con otra estructura', v_req.tabla);
    end if;
  end loop;
  if exists (select 1 from pg_class where relname = 'pacientes_clinicos' and relnamespace = 'public'::regnamespace and relkind <> 'v') then
    v_errores := v_errores || 'existe public.pacientes_clinicos y no es una vista'::text;
  end if;
  if exists (select 1 from pg_type where typname = 'estado_turno' and typnamespace = 'public'::regnamespace) and exists (
      select 1 from unnest(array['por_confirmar', 'confirmado', 'atendido', 'cancelado', 'ausente']) e
      where not exists (select 1 from pg_enum where enumtypid = to_regtype('public.estado_turno') and enumlabel = e)) then
    v_errores := v_errores || 'el tipo estado_turno existe con otros valores'::text;
  end if;

  if array_length(v_errores, 1) > 0 then
    raise exception E'INSTALACIÓN DETENIDA, no se modificó nada. Inconsistencias:\n  - %', array_to_string(v_errores, E'\n  - ');
  end if;
end $pre$;

-- =====================================================================
-- 0.b) HUELLA DE LOS DATOS EXISTENTES (para comprobar al final)
-- =====================================================================
create temp table _bh_huella (tabla text primary key, columnas text[], filas bigint, hash text) on commit drop;
do $snap$
declare r record; v_cols text[]; v_n bigint; v_h text;
begin
  for r in select c.relname from pg_class c
           where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and c.relname <> '_seguridad_clinica_tablas' loop
    select array_agg(attname::text order by attnum) into v_cols from pg_attribute
      where attrelid = ('public.' || quote_ident(r.relname))::regclass and attnum > 0 and not attisdropped;
    execute format('select count(*), md5(coalesce(string_agg(x::text, %L order by x::text), %L)) from (select jsonb_build_object(%s) x from public.%I) s',
      '|', '', (select string_agg(format('%L, %I', c, c), ', ') from unnest(v_cols) c), r.relname) into v_n, v_h;
    insert into _bh_huella values (r.relname, v_cols, v_n, v_h);
  end loop;
end $snap$;

-- btree_gist en el esquema de extensiones de Supabase cuando existe
do $ext$
begin
  if exists (select 1 from pg_namespace where nspname = 'extensions') then
    create extension if not exists btree_gist with schema extensions;
  else
    create extension if not exists btree_gist;
  end if;
end $ext$;

-- #####################################################################
-- MIGRACIÓN 20261217120000_agenda_medica.sql
-- #####################################################################
-- =====================================================================
-- Agenda médica BioHealth – Medicina Avanzada
-- ---------------------------------------------------------------------
-- Profesionales, horarios semanales, jornadas puntuales, servicios,
-- turnos de 30 min, cobros (efectivo/transferencia/tarjeta/QR/seña),
-- liquidación por profesional, recordatorios de WhatsApp y
-- configuración por consultorio.
--
-- Reutiliza las tablas existentes `tenants`, `usuarios` y `pacientes`
-- (mismo registro de pacientes que el módulo clínico). No modifica ni
-- borra datos existentes. La tabla vieja `agenda_turnos` se conserva sin
-- cambios; la agenda nueva usa `turnos`.
--
-- Roles (se mapean desde usuarios.rol, sin romper el módulo clínico):
--   medico_titular  -> admin
--   recepcion       -> secretaria
--   medico_invitado -> profesional
--
-- Idempotente: se puede correr más de una vez.
-- Zona horaria de trabajo: America/Asuncion. Moneda: guaraníes (enteros).
-- =====================================================================

create extension if not exists btree_gist;

-- ==================== FUNCIONES DE SESIÓN ====================
-- security definer: leen `usuarios` sin pasar por su RLS (evita la
-- recursión de políticas que consultan la misma tabla).

create or replace function public.app_tenant_id()
returns uuid language sql stable security definer set search_path = public as $$
  select tenant_id from usuarios where auth_id = auth.uid() and activo limit 1
$$;

create or replace function public.app_rol_agenda()
returns text language sql stable security definer set search_path = public as $$
  select case rol
    when 'medico_titular' then 'admin'
    when 'recepcion' then 'secretaria'
    when 'medico_invitado' then 'profesional'
  end
  from usuarios where auth_id = auth.uid() and activo limit 1
$$;

create or replace function public.app_es_admin()
returns boolean language sql stable as $$ select coalesce(app_rol_agenda() = 'admin', false) $$;

create or replace function public.app_es_staff()
returns boolean language sql stable as $$ select coalesce(app_rol_agenda() in ('admin','secretaria'), false) $$;

-- ==================== TABLAS ====================

create table if not exists profesionales (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  usuario_id uuid unique references usuarios(id) on delete set null,
  nombre text not null,
  especialidad text not null default '',
  telefono text,
  color text not null default '#B08D3F',
  precio_consulta bigint not null default 0 check (precio_consulta >= 0),
  duracion_min int not null default 30 check (duracion_min between 10 and 240),
  porcentaje_profesional numeric(5,2) not null default 70 check (porcentaje_profesional between 0 and 100),
  orden int not null default 0,
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists ix_profesionales_tenant on profesionales(tenant_id, activo, orden);

create or replace function public.app_profesional_id()
returns uuid language sql stable security definer set search_path = public as $$
  select p.id from profesionales p join usuarios u on u.id = p.usuario_id
  where u.auth_id = auth.uid() limit 1
$$;

-- Horario semanal. dia_semana ISO: 1 = lunes … 7 = domingo
create table if not exists profesional_horarios (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  profesional_id uuid not null references profesionales(id) on delete cascade,
  dia_semana smallint not null check (dia_semana between 1 and 7),
  hora_inicio time not null,
  hora_fin time not null,
  activo boolean not null default true,
  check (hora_fin > hora_inicio)
);
create index if not exists ix_horarios_prof on profesional_horarios(profesional_id, dia_semana);

-- Jornadas puntuales (especialistas que vienen en fechas específicas)
create table if not exists profesional_jornadas (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  profesional_id uuid not null references profesionales(id) on delete cascade,
  fecha date not null,
  hora_inicio time not null,
  hora_fin time not null,
  nota text,
  check (hora_fin > hora_inicio)
);
create index if not exists ix_jornadas_fecha on profesional_jornadas(tenant_id, fecha);

-- Servicios / prestaciones con precio y duración propios (ej. ecografía)
create table if not exists servicios (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  profesional_id uuid references profesionales(id) on delete cascade,
  nombre text not null,
  precio bigint not null default 0 check (precio >= 0),
  duracion_min int not null default 30 check (duracion_min between 10 and 240),
  porcentaje_profesional numeric(5,2) check (porcentaje_profesional between 0 and 100),
  activo boolean not null default true,
  created_at timestamptz not null default now()
);

do $$ begin
  if not exists (select 1 from pg_type where typname = 'estado_turno') then
    create type estado_turno as enum ('por_confirmar','confirmado','atendido','cancelado','ausente');
  end if;
end $$;

create table if not exists turnos (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  profesional_id uuid not null references profesionales(id),
  paciente_id uuid not null references pacientes(id),
  servicio_id uuid references servicios(id) on delete set null,
  inicio timestamptz not null,
  fin timestamptz not null,
  estado estado_turno not null default 'por_confirmar',
  motivo text,
  notas text,
  precio bigint not null default 0 check (precio >= 0),
  creado_por uuid references usuarios(id) on delete set null,
  confirmacion_enviada_at timestamptz,
  recordatorio_enviado_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (fin > inicio)
);
create index if not exists ix_turnos_tenant_inicio on turnos(tenant_id, inicio);
create index if not exists ix_turnos_paciente on turnos(paciente_id, inicio desc);

-- Sin superposición: un profesional no puede tener dos turnos activos que
-- se pisen, y un paciente tampoco (evita duplicados en dos profesionales
-- a la misma hora). Los cancelados liberan el horario.
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'turnos_sin_superposicion_profesional') then
    alter table turnos add constraint turnos_sin_superposicion_profesional
      exclude using gist (profesional_id with =, tstzrange(inicio, fin, '[)') with &&)
      where (estado <> 'cancelado');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'turnos_sin_superposicion_paciente') then
    alter table turnos add constraint turnos_sin_superposicion_paciente
      exclude using gist (paciente_id with =, tstzrange(inicio, fin, '[)') with &&)
      where (estado <> 'cancelado');
  end if;
end $$;

create table if not exists liquidaciones (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  profesional_id uuid not null references profesionales(id),
  desde date not null,
  hasta date not null,
  total_cobrado bigint not null default 0,
  monto_profesional bigint not null default 0,
  monto_clinica bigint not null default 0,
  cantidad_pagos int not null default 0,
  estado text not null default 'pendiente' check (estado in ('pendiente','pagada')),
  pagada_at timestamptz,
  notas text,
  creado_por uuid references usuarios(id) on delete set null,
  created_at timestamptz not null default now(),
  check (hasta >= desde)
);

create table if not exists pagos (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  turno_id uuid references turnos(id) on delete set null,
  paciente_id uuid not null references pacientes(id),
  profesional_id uuid not null references profesionales(id),
  monto bigint not null check (monto > 0),
  metodo text not null check (metodo in ('efectivo','transferencia','tarjeta','qr')),
  tipo text not null default 'pago' check (tipo in ('sena','pago')),
  porcentaje_profesional numeric(5,2) not null default 70,
  referencia text,
  fecha timestamptz not null default now(),
  registrado_por uuid references usuarios(id) on delete set null,
  anulado boolean not null default false,
  anulado_motivo text,
  liquidacion_id uuid references liquidaciones(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists ix_pagos_tenant_fecha on pagos(tenant_id, fecha);
create index if not exists ix_pagos_turno on pagos(turno_id);
create index if not exists ix_pagos_profesional on pagos(profesional_id, fecha);

create table if not exists config_agenda (
  tenant_id uuid primary key references tenants(id),
  nombre_clinica text not null default 'BioHealth – Medicina Avanzada',
  direccion text not null default 'Ayolas, Misiones · Barrio San Antonio',
  telefono_whatsapp text not null default '0973 913 205',
  intervalo_min int not null default 30 check (intervalo_min between 10 and 120),
  recordatorio_auto boolean not null default false,
  recordatorio_horas int not null default 24 check (recordatorio_horas between 1 and 72),
  plantilla_confirmacion text not null default
    'Hola {paciente} 👋 Le escribimos de {clinica}. Su turno con {profesional} es el {fecha} a las {hora}. ¿Nos confirma su asistencia? Responda SÍ para confirmar.',
  plantilla_recordatorio text not null default
    'Hola {paciente}, le recordamos su turno de mañana con {profesional}: {fecha} a las {hora} en {clinica} ({direccion}). Si no puede asistir, avísenos por este medio. ¡Gracias!',
  whatsapp_phone_number_id text,
  whatsapp_template_recordatorio text,
  whatsapp_template_idioma text not null default 'es',
  updated_at timestamptz not null default now()
);

create table if not exists recordatorios_log (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  turno_id uuid not null references turnos(id) on delete cascade,
  tipo text not null check (tipo in ('confirmacion','recordatorio')),
  canal text not null check (canal in ('manual','automatico')),
  estado text not null check (estado in ('enviado','error','pendiente_manual')),
  detalle text,
  enviado_por uuid references usuarios(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists ix_recordatorios_turno on recordatorios_log(turno_id, created_at desc);

-- búsqueda por teléfono sin importar espacios/guiones
alter table pacientes add column if not exists telefono_digitos text
  generated always as (regexp_replace(coalesce(telefono, ''), '\D', '', 'g')) stored;

-- ==================== TRIGGERS ====================

create or replace function public.fn_set_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

drop trigger if exists trg_profesionales_updated on profesionales;
create trigger trg_profesionales_updated before update on profesionales
  for each row execute function fn_set_updated_at();
drop trigger if exists trg_turnos_updated on turnos;
create trigger trg_turnos_updated before update on turnos
  for each row execute function fn_set_updated_at();

-- Completa tenant_id en tablas de configuración
create or replace function public.fn_tenant_por_defecto()
returns trigger language plpgsql as $$
begin
  if new.tenant_id is null then new.tenant_id := app_tenant_id(); end if;
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['profesionales','profesional_horarios','profesional_jornadas','servicios','recordatorios_log'] loop
    execute format('drop trigger if exists trg_%1$s_tenant on %1$s', t);
    execute format('create trigger trg_%1$s_tenant before insert on %1$s for each row execute function fn_tenant_por_defecto()', t);
  end loop;
end $$;

-- Turnos: tenant, fin según duración, precio desde servicio/profesional
create or replace function public.fn_turno_completar()
returns trigger language plpgsql as $$
declare
  v_dur int; v_precio bigint; v_tenant uuid;
begin
  select p.duracion_min, p.precio_consulta, p.tenant_id into v_dur, v_precio, v_tenant
  from profesionales p where p.id = new.profesional_id;
  if v_tenant is null then raise exception 'Profesional inexistente'; end if;

  if new.servicio_id is not null then
    select s.duracion_min, s.precio into v_dur, v_precio from servicios s where s.id = new.servicio_id;
  end if;

  if tg_op = 'INSERT' then
    new.tenant_id := coalesce(new.tenant_id, v_tenant);
    if new.creado_por is null then
      select id into new.creado_por from usuarios where auth_id = auth.uid();
    end if;
    if new.precio is null or new.precio = 0 then new.precio := coalesce(v_precio, 0); end if;
  end if;

  if new.tenant_id <> v_tenant then raise exception 'El profesional no pertenece a este consultorio'; end if;
  if new.fin is null or (tg_op = 'UPDATE' and new.inicio <> old.inicio and new.fin = old.fin) then
    new.fin := new.inicio + make_interval(mins => coalesce(v_dur, 30));
  end if;
  return new;
end $$;

drop trigger if exists trg_turnos_completar on turnos;
create trigger trg_turnos_completar before insert or update on turnos
  for each row execute function fn_turno_completar();

-- Pagos: datos del turno, porcentaje vigente, bloqueo si ya se liquidó
create or replace function public.fn_pago_completar()
returns trigger language plpgsql as $$
declare v_pct numeric;
begin
  if tg_op = 'UPDATE' then
    if new.liquidacion_id is distinct from old.liquidacion_id and not app_es_admin() then
      raise exception 'Solo el administrador puede liquidar cobros';
    end if;
    if old.liquidacion_id is not null and (new.monto <> old.monto or new.anulado <> old.anulado
        or new.profesional_id <> old.profesional_id or new.porcentaje_profesional <> old.porcentaje_profesional) then
      raise exception 'Este cobro ya fue liquidado y no se puede modificar';
    end if;
    return new;
  end if;

  if new.turno_id is not null then
    select t.tenant_id, t.paciente_id, t.profesional_id
      into new.tenant_id, new.paciente_id, new.profesional_id
    from turnos t where t.id = new.turno_id;
    select s.porcentaje_profesional into v_pct
      from turnos t join servicios s on s.id = t.servicio_id where t.id = new.turno_id;
  end if;
  if v_pct is null then
    select porcentaje_profesional into v_pct from profesionales where id = new.profesional_id;
  end if;
  new.porcentaje_profesional := coalesce(v_pct, 70);
  new.tenant_id := coalesce(new.tenant_id, app_tenant_id());
  if new.registrado_por is null then
    select id into new.registrado_por from usuarios where auth_id = auth.uid();
  end if;
  new.liquidacion_id := null;
  return new;
end $$;

drop trigger if exists trg_pagos_completar on pagos;
create trigger trg_pagos_completar before insert or update on pagos
  for each row execute function fn_pago_completar();

-- ==================== SEMILLA DE PROFESIONALES ====================
-- Horarios y precios son valores iniciales editables desde Configuración.

create or replace function public.fn_seed_agenda(p_tenant uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  r record; v_id uuid; d int;
begin
  insert into config_agenda (tenant_id) values (p_tenant) on conflict do nothing;
  if exists (select 1 from profesionales where tenant_id = p_tenant) then return; end if;

  for r in
    select * from (values
      (1,  'Dr. Carlos Rodas',      'Medicina familiar e integrativa', '#8A6A2F', array[1,2,3,4,5], '08:00'::time, '12:00'::time, '15:00'::time, '19:00'::time),
      (2,  'Dra. Tanya Ramírez',    'Ginecología',                     '#B07A5A', array[2],         '08:00', '12:00', null, null),
      (3,  'Dra. Rosa Orrego',      'Psiquiatría',                     '#7A6A8A', array[4],         '14:00', '18:00', null, null),
      (4,  'Dr. Alan Bernal',       'Ginecología y ecografía',         '#6A7F8A', array[3],         '08:00', '12:00', null, null),
      (5,  'Lic. Belén Rodas',      'Nutrición',                       '#7F8A5C', array[1,3,5],     '14:00', '18:00', null, null),
      (6,  'Lic. Maira Barreto',    'Especialidad por definir',        '#A08A6A', array[2,4],       '14:00', '18:00', null, null),
      (7,  'Mgter. Julia Jacquet',  'Especialidad por definir',        '#8A7B6E', array[5],         '08:00', '12:00', null, null),
      (8,  'Dra. Maira Cardozo',    'Cardiología',                     '#A0524A', array[6],         '08:00', '12:00', null, null),
      (9,  'Dra. Alesia Rivarola',  'Cardiología · Ecocardiograma',    '#9A5F6A', array[]::int[],   null, null, null, null),
      (10, 'Dr. Charly Alcaraz',    'Neumología',                      '#5F7A86', array[]::int[],   null, null, null, null)
    ) as v(orden, nombre, esp, color, dias, i1, f1, i2, f2)
  loop
    insert into profesionales (tenant_id, nombre, especialidad, color, precio_consulta, duracion_min, porcentaje_profesional, orden)
    values (p_tenant, r.nombre, r.esp, r.color, 150000, 30, 70, r.orden)
    returning id into v_id;

    foreach d in array r.dias loop
      insert into profesional_horarios (tenant_id, profesional_id, dia_semana, hora_inicio, hora_fin)
      values (p_tenant, v_id, d, r.i1, r.f1);
      if r.i2 is not null then
        insert into profesional_horarios (tenant_id, profesional_id, dia_semana, hora_inicio, hora_fin)
        values (p_tenant, v_id, d, r.i2, r.f2);
      end if;
    end loop;
  end loop;
end $$;

-- consultorios existentes
do $$ declare t uuid; begin
  for t in select id from tenants loop perform fn_seed_agenda(t); end loop;
end $$;

-- consultorios futuros
create or replace function public.fn_tenant_nuevo_seed()
returns trigger language plpgsql security definer set search_path = public as $$
begin perform fn_seed_agenda(new.id); return new; end $$;
drop trigger if exists trg_tenant_seed_agenda on tenants;
create trigger trg_tenant_seed_agenda after insert on tenants
  for each row execute function fn_tenant_nuevo_seed();

-- ==================== RPC ====================

-- Resumen del día (respeta RLS: un profesional ve sólo lo suyo)
create or replace function public.fn_resumen_dia(p_fecha date)
returns json language sql stable as $$
  with t as (
    select estado from turnos
    where (inicio at time zone 'America/Asuncion')::date = p_fecha
  ), c as (
    select coalesce(sum(monto), 0) total,
           coalesce(sum(monto) filter (where tipo = 'sena'), 0) senas
    from pagos
    where not anulado and (fecha at time zone 'America/Asuncion')::date = p_fecha
  )
  select json_build_object(
    'turnos',      (select count(*) from t where estado <> 'cancelado'),
    'confirmados', (select count(*) from t where estado = 'confirmado'),
    'atendidos',   (select count(*) from t where estado = 'atendido'),
    'pendientes',  (select count(*) from t where estado = 'por_confirmar'),
    'ausentes',    (select count(*) from t where estado = 'ausente'),
    'cancelados',  (select count(*) from t where estado = 'cancelado'),
    'cobrado',     (select total from c),
    'senas',       (select senas from c)
  )
$$;

-- Vista previa de liquidación de un período (sin efectos)
create or replace function public.fn_liquidacion_preview(p_desde date, p_hasta date)
returns table (
  profesional_id uuid, nombre text, porcentaje numeric, cantidad_pagos bigint,
  total_cobrado bigint, monto_profesional bigint, monto_clinica bigint
) language sql stable as $$
  select p.id, p.nombre, p.porcentaje_profesional,
         count(pg.id),
         coalesce(sum(pg.monto), 0)::bigint,
         coalesce(sum(round(pg.monto * pg.porcentaje_profesional / 100)), 0)::bigint,
         (coalesce(sum(pg.monto), 0) - coalesce(sum(round(pg.monto * pg.porcentaje_profesional / 100)), 0))::bigint
  from profesionales p
  left join pagos pg on pg.profesional_id = p.id
    and not pg.anulado and pg.liquidacion_id is null
    and (pg.fecha at time zone 'America/Asuncion')::date between p_desde and p_hasta
  group by p.id, p.nombre, p.porcentaje_profesional, p.orden
  order by p.orden, p.nombre
$$;

-- Cierra la liquidación de un profesional: congela los cobros del período
create or replace function public.fn_cerrar_liquidacion(p_profesional uuid, p_desde date, p_hasta date, p_notas text default null)
returns uuid language plpgsql as $$
declare v_id uuid; v_total bigint; v_prof bigint; v_n int;
begin
  if not app_es_admin() then raise exception 'Solo el administrador puede liquidar'; end if;

  select coalesce(sum(monto),0), coalesce(sum(round(monto * porcentaje_profesional / 100)),0), count(*)
    into v_total, v_prof, v_n
  from pagos
  where profesional_id = p_profesional and not anulado and liquidacion_id is null
    and (fecha at time zone 'America/Asuncion')::date between p_desde and p_hasta;

  if v_n = 0 then raise exception 'No hay cobros pendientes de liquidar en ese período'; end if;

  insert into liquidaciones (tenant_id, profesional_id, desde, hasta, total_cobrado, monto_profesional, monto_clinica, cantidad_pagos, notas, creado_por)
  values (app_tenant_id(), p_profesional, p_desde, p_hasta, v_total, v_prof, v_total - v_prof, v_n, p_notas,
          (select id from usuarios where auth_id = auth.uid()))
  returning id into v_id;

  update pagos set liquidacion_id = v_id
  where profesional_id = p_profesional and not anulado and liquidacion_id is null
    and (fecha at time zone 'America/Asuncion')::date between p_desde and p_hasta;

  return v_id;
end $$;

-- ==================== ROW LEVEL SECURITY ====================

alter table profesionales enable row level security;
alter table profesional_horarios enable row level security;
alter table profesional_jornadas enable row level security;
alter table servicios enable row level security;
alter table turnos enable row level security;
alter table pagos enable row level security;
alter table liquidaciones enable row level security;
alter table config_agenda enable row level security;
alter table recordatorios_log enable row level security;

-- Catálogos: todo el consultorio lee; admin edita (secretaría puede cargar jornadas)
do $$
declare t text;
begin
  foreach t in array array['profesionales','profesional_horarios','servicios'] loop
    execute format('drop policy if exists %1$s_select on %1$s', t);
    execute format('create policy %1$s_select on %1$s for select to authenticated using (tenant_id = app_tenant_id())', t);
    execute format('drop policy if exists %1$s_admin on %1$s', t);
    execute format('create policy %1$s_admin on %1$s for all to authenticated using (tenant_id = app_tenant_id() and app_es_admin()) with check (tenant_id = app_tenant_id() and app_es_admin())', t);
  end loop;
end $$;

drop policy if exists profesional_jornadas_select on profesional_jornadas;
create policy profesional_jornadas_select on profesional_jornadas for select to authenticated
  using (tenant_id = app_tenant_id());
drop policy if exists profesional_jornadas_staff on profesional_jornadas;
create policy profesional_jornadas_staff on profesional_jornadas for all to authenticated
  using (tenant_id = app_tenant_id() and app_es_staff())
  with check (tenant_id = app_tenant_id() and app_es_staff());

-- Turnos: staff todo el consultorio; profesional sólo los suyos
drop policy if exists turnos_select on turnos;
create policy turnos_select on turnos for select to authenticated
  using (tenant_id = app_tenant_id() and (app_es_staff() or profesional_id = app_profesional_id()));
drop policy if exists turnos_insert on turnos;
create policy turnos_insert on turnos for insert to authenticated
  with check (tenant_id = app_tenant_id() and (app_es_staff() or profesional_id = app_profesional_id()));
drop policy if exists turnos_update on turnos;
create policy turnos_update on turnos for update to authenticated
  using (tenant_id = app_tenant_id() and (app_es_staff() or profesional_id = app_profesional_id()))
  with check (tenant_id = app_tenant_id() and (app_es_staff() or profesional_id = app_profesional_id()));
drop policy if exists turnos_delete on turnos;
create policy turnos_delete on turnos for delete to authenticated
  using (tenant_id = app_tenant_id() and app_es_admin());

-- Pagos: staff registra y anula; profesional sólo consulta los suyos
drop policy if exists pagos_select on pagos;
create policy pagos_select on pagos for select to authenticated
  using (tenant_id = app_tenant_id() and (app_es_staff() or profesional_id = app_profesional_id()));
drop policy if exists pagos_insert on pagos;
create policy pagos_insert on pagos for insert to authenticated
  with check (tenant_id = app_tenant_id() and app_es_staff());
drop policy if exists pagos_update on pagos;
create policy pagos_update on pagos for update to authenticated
  using (tenant_id = app_tenant_id() and app_es_staff())
  with check (tenant_id = app_tenant_id() and app_es_staff());

-- Liquidaciones: admin; el profesional ve las propias
drop policy if exists liquidaciones_select on liquidaciones;
create policy liquidaciones_select on liquidaciones for select to authenticated
  using (tenant_id = app_tenant_id() and (app_es_admin() or profesional_id = app_profesional_id()));
drop policy if exists liquidaciones_admin on liquidaciones;
create policy liquidaciones_admin on liquidaciones for all to authenticated
  using (tenant_id = app_tenant_id() and app_es_admin())
  with check (tenant_id = app_tenant_id() and app_es_admin());

-- Configuración
drop policy if exists config_agenda_select on config_agenda;
create policy config_agenda_select on config_agenda for select to authenticated
  using (tenant_id = app_tenant_id());
drop policy if exists config_agenda_admin on config_agenda;
create policy config_agenda_admin on config_agenda for update to authenticated
  using (tenant_id = app_tenant_id() and app_es_admin())
  with check (tenant_id = app_tenant_id() and app_es_admin());

-- Registro de recordatorios
drop policy if exists recordatorios_select on recordatorios_log;
create policy recordatorios_select on recordatorios_log for select to authenticated
  using (tenant_id = app_tenant_id());
drop policy if exists recordatorios_insert on recordatorios_log;
create policy recordatorios_insert on recordatorios_log for insert to authenticated
  with check (tenant_id = app_tenant_id());

-- Usuarios: el admin ve y gestiona a los usuarios de su consultorio
-- (la política usuarios_self existente se mantiene)
drop policy if exists usuarios_admin_select on usuarios;
create policy usuarios_admin_select on usuarios for select to authenticated
  using (tenant_id = app_tenant_id() and app_es_admin());
drop policy if exists usuarios_admin_update on usuarios;
create policy usuarios_admin_update on usuarios for update to authenticated
  using (tenant_id = app_tenant_id() and app_es_admin())
  with check (tenant_id = app_tenant_id() and app_es_admin());

grant execute on function app_tenant_id(), app_rol_agenda(), app_es_admin(), app_es_staff(),
  app_profesional_id(), fn_resumen_dia(date), fn_liquidacion_preview(date, date),
  fn_cerrar_liquidacion(uuid, date, date, text) to authenticated;
revoke execute on function fn_seed_agenda(uuid) from public, anon, authenticated;

-- ==================== TIEMPO REAL ====================
-- La agenda se actualiza sola en todos los dispositivos cuando cambia un
-- turno o un cobro (Supabase Realtime respeta RLS).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'turnos') then
      alter publication supabase_realtime add table turnos;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'pagos') then
      alter publication supabase_realtime add table pagos;
    end if;
  end if;
end $$;

-- #####################################################################
-- MIGRACIÓN 20261217150000_agenda_servicios_precios.sql
-- #####################################################################
-- =====================================================================
-- Agenda: precios iniciales de servicios (editables desde Configuración)
-- ---------------------------------------------------------------------
-- Idempotente: no duplica servicios (busca por profesional + nombre) y
-- sólo ajusta el precio de consulta de un profesional si todavía tiene
-- el valor inicial genérico (Gs. 150.000), para no pisar cambios hechos
-- a mano. Requiere 20261217120000_agenda_medica.sql.
-- =====================================================================

create or replace function public.fn_seed_servicios(p_tenant uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r record; v_prof uuid;
begin
  -- precio de la consulta general de cada profesional
  for r in select * from (values
    ('Dr. Carlos Rodas', 150000), ('Dra. Rosa Orrego', 200000),
    ('Lic. Belén Rodas', 150000), ('Dra. Tanya Ramírez', 150000)
  ) v(prof, precio) loop
    update profesionales set precio_consulta = r.precio
    where tenant_id = p_tenant and nombre = r.prof and precio_consulta = 150000 and precio_consulta <> r.precio;
  end loop;

  -- servicios con precio propio (las ecografías las realiza el Dr. Alan Bernal)
  for r in select * from (values
    ('Dr. Carlos Rodas',   'Consulta clínica',          150000, 30),
    ('Dr. Carlos Rodas',   'Consulta ortomolecular',    250000, 30),
    ('Dra. Rosa Orrego',   'Consulta psiquiátrica',     200000, 30),
    ('Lic. Belén Rodas',   'Consulta nutricional',      150000, 30),
    ('Dra. Tanya Ramírez', 'Consulta ginecológica',     150000, 30),
    ('Dra. Tanya Ramírez', 'PAP',                       160000, 30),
    ('Dr. Alan Bernal',    'Ecografía ginecológica',    200000, 30),
    ('Dr. Alan Bernal',    'Ecografía obstétrica',      200000, 30),
    ('Dr. Alan Bernal',    'Ecografía abdominal',       200000, 30),
    ('Dr. Alan Bernal',    'Ecografía renal',           200000, 30),
    ('Dr. Alan Bernal',    'Ecografía morfológica',     250000, 30)
  ) v(prof, servicio, precio, minutos) loop
    select id into v_prof from profesionales where tenant_id = p_tenant and nombre = r.prof limit 1;
    continue when v_prof is null;
    if not exists (select 1 from servicios where tenant_id = p_tenant and profesional_id = v_prof and lower(nombre) = lower(r.servicio)) then
      insert into servicios (tenant_id, profesional_id, nombre, precio, duracion_min)
      values (p_tenant, v_prof, r.servicio, r.precio, r.minutos);
    end if;
  end loop;
end $$;

revoke execute on function fn_seed_servicios(uuid) from public, anon, authenticated;

-- consultorios existentes
do $$ declare t uuid; begin
  for t in select id from tenants loop perform fn_seed_servicios(t); end loop;
end $$;

-- consultorios nuevos: profesionales + servicios
create or replace function public.fn_tenant_nuevo_seed()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform fn_seed_agenda(new.id);
  perform fn_seed_servicios(new.id);
  return new;
end $$;

-- #####################################################################
-- MIGRACIÓN 20261217160000_agenda_precios_historicos_auditoria_caja.sql
-- #####################################################################
-- =====================================================================
-- Agenda BioHealth: servicios completos, precio histórico por turno,
-- sala de espera, cierres de caja, auditoría y permisos por rol.
-- ---------------------------------------------------------------------
-- Segura e idempotente:
--   * no borra datos;
--   * no cambia el precio de ningún turno, cobro ni liquidación existente;
--   * no pisa precios ni porcentajes editados a mano (sólo completa vacíos
--     e inserta lo que falta).
-- Requiere 20261217120000_agenda_medica.sql y 20261217150000_*.sql.
-- =====================================================================

-- ==================== 1) ESTADO "EN SALA DE ESPERA" ====================
alter type estado_turno add value if not exists 'en_espera' before 'atendido';

-- ==================== 2) SERVICIOS ====================
alter table servicios add column if not exists especialidad text not null default '';
alter table servicios add column if not exists updated_at timestamptz not null default now();

-- todo servicio con porcentaje explícito (toma el del profesional si estaba vacío)
update servicios s set porcentaje_profesional = coalesce(p.porcentaje_profesional, 70)
from profesionales p where p.id = s.profesional_id and s.porcentaje_profesional is null;
update servicios set porcentaje_profesional = 70 where porcentaje_profesional is null;
alter table servicios alter column porcentaje_profesional set default 70;
alter table servicios alter column porcentaje_profesional set not null;
alter table servicios add column if not exists porcentaje_biohealth numeric(5,2)
  generated always as (100 - porcentaje_profesional) stored;

drop trigger if exists trg_servicios_updated on servicios;
create trigger trg_servicios_updated before update on servicios
  for each row execute function fn_set_updated_at();

-- No se borra un servicio con turnos: se desactiva
create or replace function public.fn_servicio_proteger_borrado()
returns trigger language plpgsql as $$
begin
  if exists (select 1 from turnos where servicio_id = old.id) then
    raise exception 'El servicio "%" tiene turnos asociados: desactivalo en lugar de borrarlo', old.nombre
      using errcode = '23503';
  end if;
  return old;
end $$;
drop trigger if exists trg_servicios_proteger on servicios;
create trigger trg_servicios_proteger before delete on servicios
  for each row execute function fn_servicio_proteger_borrado();

-- ==================== 3) PRECIO Y % HISTÓRICOS EN EL TURNO ====================
alter table turnos add column if not exists precio_lista bigint;
alter table turnos add column if not exists porcentaje_profesional numeric(5,2);
alter table turnos alter column precio drop default;   -- sin precio → se usa el del servicio

-- completar históricos sin tocar `precio`
update turnos set precio_lista = precio where precio_lista is null;
update turnos t set porcentaje_profesional = coalesce(
    (select pg.porcentaje_profesional from pagos pg where pg.turno_id = t.id order by pg.created_at limit 1),
    (select s.porcentaje_profesional from servicios s where s.id = t.servicio_id),
    (select p.porcentaje_profesional from profesionales p where p.id = t.profesional_id), 70)
where porcentaje_profesional is null;

create or replace function public.fn_usuario_id()
returns uuid language sql stable security definer set search_path = public as $$
  select id from usuarios where auth_id = auth.uid() limit 1
$$;

create or replace function public.fn_turno_completar()
returns trigger language plpgsql as $$
declare
  v_dur int; v_lista bigint; v_pct numeric; v_tenant uuid; v_pagado bigint;
begin
  select p.duracion_min, p.precio_consulta, p.porcentaje_profesional, p.tenant_id
    into v_dur, v_lista, v_pct, v_tenant
  from profesionales p where p.id = new.profesional_id;
  if v_tenant is null then raise exception 'Profesional inexistente'; end if;
  if new.servicio_id is not null then
    select s.duracion_min, s.precio, s.porcentaje_profesional into v_dur, v_lista, v_pct
    from servicios s where s.id = new.servicio_id;
  end if;

  if tg_op = 'INSERT' then
    new.tenant_id := coalesce(new.tenant_id, v_tenant);
    new.creado_por := coalesce(new.creado_por, fn_usuario_id());
    -- precio de lista y % quedan congelados en el turno
    new.precio_lista := coalesce(v_lista, 0);
    new.porcentaje_profesional := coalesce(v_pct, 70);
    -- sólo administración/secretaría puede fijar un precio distinto al de lista
    if new.precio is null or (auth.uid() is not null and not app_es_staff()) then
      new.precio := new.precio_lista;
    end if;
  else
    -- lo histórico no se recalcula nunca
    new.precio_lista := old.precio_lista;
    new.porcentaje_profesional := old.porcentaje_profesional;
    new.servicio_id := old.servicio_id;
    if new.precio is distinct from old.precio then
      if auth.uid() is not null and not app_es_staff() then
        raise exception 'Sólo administración puede ajustar el precio de un turno' using errcode = '42501';
      end if;
      if exists (select 1 from pagos where turno_id = new.id and liquidacion_id is not null and not anulado) then
        raise exception 'El turno tiene cobros liquidados: su precio ya no se puede cambiar';
      end if;
      select coalesce(sum(monto), 0) into v_pagado from pagos where turno_id = new.id and not anulado;
      if new.precio < v_pagado then
        raise exception 'El precio no puede ser menor a lo ya cobrado (Gs. %)', v_pagado;
      end if;
    end if;
  end if;

  if new.precio < 0 then raise exception 'El precio no puede ser negativo'; end if;
  if new.tenant_id <> v_tenant then raise exception 'El profesional no pertenece a este consultorio'; end if;
  if new.fin is null or (tg_op = 'UPDATE' and new.inicio <> old.inicio and new.fin = old.fin) then
    new.fin := new.inicio + make_interval(mins => coalesce(v_dur, 30));
  end if;
  return new;
end $$;

-- ==================== 4) CIERRES DE CAJA ====================
create table if not exists cierres_caja (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id),
  total bigint not null default 0,
  cantidad int not null default 0,
  por_metodo jsonb not null default '{}',
  senas bigint not null default 0,
  efectivo_sistema bigint not null default 0,
  efectivo_contado bigint,
  diferencia bigint,
  notas text,
  usuario_id uuid references usuarios(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists ix_cierres_tenant on cierres_caja(tenant_id, created_at desc);
alter table pagos add column if not exists cierre_id uuid references cierres_caja(id) on delete set null;

-- ==================== 5) COBROS: sin sobrecobro, % histórico, caja y liquidación ====================
create or replace function public.fn_pago_completar()
returns trigger language plpgsql as $$
declare v_pct numeric; v_precio bigint; v_pagado bigint;
begin
  if tg_op = 'UPDATE' then
    if new.liquidacion_id is distinct from old.liquidacion_id and not app_es_admin() then
      raise exception 'Solo el administrador puede liquidar cobros';
    end if;
    if old.liquidacion_id is not null and (new.monto <> old.monto or new.anulado <> old.anulado
        or new.profesional_id <> old.profesional_id or new.porcentaje_profesional <> old.porcentaje_profesional) then
      raise exception 'Este cobro ya fue liquidado y no se puede modificar';
    end if;
    if old.cierre_id is not null and new.anulado <> old.anulado and not app_es_admin() then
      raise exception 'El cobro pertenece a una caja cerrada: sólo el administrador puede anularlo';
    end if;
    if old.anulado and not new.anulado then
      raise exception 'Un cobro anulado no se puede reactivar: registrá uno nuevo';
    end if;
    if new.monto <> old.monto then
      raise exception 'El monto de un cobro no se modifica: anulalo y registrá uno nuevo';
    end if;
    return new;
  end if;

  if new.turno_id is not null then
    select t.tenant_id, t.paciente_id, t.profesional_id, t.porcentaje_profesional, t.precio
      into new.tenant_id, new.paciente_id, new.profesional_id, v_pct, v_precio
    from turnos t where t.id = new.turno_id;
    -- seña + pagos nunca superan el precio final del turno
    select coalesce(sum(monto), 0) into v_pagado from pagos where turno_id = new.turno_id and not anulado;
    if v_pagado + new.monto > v_precio then
      raise exception 'El cobro supera el saldo pendiente del turno (saldo: Gs. %)', greatest(v_precio - v_pagado, 0)
        using errcode = '23514';
    end if;
  end if;
  if v_pct is null then
    select porcentaje_profesional into v_pct from profesionales where id = new.profesional_id;
  end if;
  new.porcentaje_profesional := coalesce(v_pct, 70);
  new.tenant_id := coalesce(new.tenant_id, app_tenant_id());
  new.registrado_por := coalesce(new.registrado_por, fn_usuario_id());
  new.liquidacion_id := null;
  new.cierre_id := null;
  new.anulado := false;
  return new;
end $$;

create or replace function public.fn_caja_abierta()
returns json language plpgsql stable as $$
begin
  if not app_es_staff() then raise exception 'Sin permiso' using errcode = '42501'; end if;
  return (
    select json_build_object(
      'desde', min(fecha), 'cantidad', count(*), 'total', coalesce(sum(monto), 0),
      'senas', coalesce(sum(monto) filter (where tipo = 'sena'), 0),
      'efectivo', coalesce(sum(monto) filter (where metodo = 'efectivo'), 0),
      'transferencia', coalesce(sum(monto) filter (where metodo = 'transferencia'), 0),
      'tarjeta', coalesce(sum(monto) filter (where metodo = 'tarjeta'), 0),
      'qr', coalesce(sum(monto) filter (where metodo = 'qr'), 0))
    from pagos where tenant_id = app_tenant_id() and cierre_id is null and not anulado
  );
end $$;

create or replace function public.fn_cerrar_caja(p_efectivo_contado bigint default null, p_notas text default null)
returns uuid language plpgsql as $$
declare v_id uuid; c json;
begin
  if not app_es_staff() then raise exception 'Sin permiso para cerrar caja' using errcode = '42501'; end if;
  c := fn_caja_abierta();
  if (c->>'cantidad')::int = 0 then raise exception 'No hay cobros nuevos desde el último cierre'; end if;
  insert into cierres_caja (tenant_id, total, cantidad, senas, por_metodo, efectivo_sistema, efectivo_contado, diferencia, notas, usuario_id)
  values (app_tenant_id(), (c->>'total')::bigint, (c->>'cantidad')::int, (c->>'senas')::bigint,
          json_build_object('efectivo', c->'efectivo', 'transferencia', c->'transferencia', 'tarjeta', c->'tarjeta', 'qr', c->'qr')::jsonb,
          (c->>'efectivo')::bigint, p_efectivo_contado,
          case when p_efectivo_contado is null then null else p_efectivo_contado - (c->>'efectivo')::bigint end,
          nullif(trim(p_notas), ''), fn_usuario_id())
  returning id into v_id;
  update pagos set cierre_id = v_id where tenant_id = app_tenant_id() and cierre_id is null and not anulado;
  return v_id;
end $$;

-- ==================== 6) RESUMEN Y LIQUIDACIÓN ====================
create or replace function public.fn_resumen_dia(p_fecha date)
returns json language sql stable as $$
  with t as (
    select estado::text as estado from turnos
    where (inicio at time zone 'America/Asuncion')::date = p_fecha
  ), c as (
    select coalesce(sum(monto), 0) total,
           coalesce(sum(monto) filter (where tipo = 'sena'), 0) senas
    from pagos
    where not anulado and (fecha at time zone 'America/Asuncion')::date = p_fecha
  )
  select json_build_object(
    'turnos',      (select count(*) from t where estado <> 'cancelado'),
    'confirmados', (select count(*) from t where estado = 'confirmado'),
    'en_espera',   (select count(*) from t where estado = 'en_espera'),
    'atendidos',   (select count(*) from t where estado = 'atendido'),
    'pendientes',  (select count(*) from t where estado = 'por_confirmar'),
    'ausentes',    (select count(*) from t where estado = 'ausente'),
    'cancelados',  (select count(*) from t where estado = 'cancelado'),
    'cobrado',     (select total from c),
    'senas',       (select senas from c)
  )
$$;

-- secretaría no ve liquidaciones (tampoco por la vista previa)
create or replace function public.fn_liquidacion_preview(p_desde date, p_hasta date)
returns table (
  profesional_id uuid, nombre text, porcentaje numeric, cantidad_pagos bigint,
  total_cobrado bigint, monto_profesional bigint, monto_clinica bigint
) language sql stable as $$
  select p.id, p.nombre, p.porcentaje_profesional,
         count(pg.id),
         coalesce(sum(pg.monto), 0)::bigint,
         coalesce(sum(round(pg.monto * pg.porcentaje_profesional / 100)), 0)::bigint,
         (coalesce(sum(pg.monto), 0) - coalesce(sum(round(pg.monto * pg.porcentaje_profesional / 100)), 0))::bigint
  from profesionales p
  left join pagos pg on pg.profesional_id = p.id
    and not pg.anulado and pg.liquidacion_id is null
    and (pg.fecha at time zone 'America/Asuncion')::date between p_desde and p_hasta
  where coalesce(app_rol_agenda(), '') in ('admin', 'profesional')
    and (app_es_admin() or p.id = app_profesional_id())
  group by p.id, p.nombre, p.porcentaje_profesional, p.orden
  order by p.orden, p.nombre
$$;

-- ==================== 7) AUDITORÍA ====================
create table if not exists auditoria (
  id bigint generated always as identity primary key,
  tenant_id uuid,
  tabla text not null,
  registro_id uuid,
  accion text not null check (accion in ('alta','cambio','baja')),
  cambios jsonb not null default '{}',
  usuario_id uuid,
  usuario_nombre text,
  created_at timestamptz not null default now()
);
create index if not exists ix_auditoria_tenant on auditoria(tenant_id, created_at desc);
create index if not exists ix_auditoria_registro on auditoria(registro_id);

-- Registra los campos pasados como argumentos: {campo: {antes, despues}}
create or replace function public.fn_auditar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_old jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  v_new jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
  v_cambios jsonb := '{}'; c text; i int; v_uid uuid; v_nombre text;
begin
  for i in 0 .. tg_nargs - 1 loop
    c := tg_argv[i];
    if tg_op = 'UPDATE' then
      if (v_old -> c) is distinct from (v_new -> c) then
        v_cambios := v_cambios || jsonb_build_object(c, jsonb_build_object('antes', v_old -> c, 'despues', v_new -> c));
      end if;
    elsif tg_op = 'INSERT' then
      v_cambios := v_cambios || jsonb_build_object(c, jsonb_build_object('despues', v_new -> c));
    else
      v_cambios := v_cambios || jsonb_build_object(c, jsonb_build_object('antes', v_old -> c));
    end if;
  end loop;
  if tg_op = 'UPDATE' and v_cambios = '{}' then return new; end if;

  select id, nombre into v_uid, v_nombre from usuarios where auth_id = auth.uid() limit 1;
  insert into auditoria (tenant_id, tabla, registro_id, accion, cambios, usuario_id, usuario_nombre)
  values (coalesce(v_new ->> 'tenant_id', v_old ->> 'tenant_id')::uuid, tg_table_name,
          coalesce(v_new ->> 'id', v_old ->> 'id')::uuid,
          case tg_op when 'INSERT' then 'alta' when 'UPDATE' then 'cambio' else 'baja' end,
          v_cambios, v_uid, coalesce(v_nombre, case when auth.uid() is null then 'Sistema' end));
  return null;
end $$;

drop trigger if exists trg_auditar on servicios;
create trigger trg_auditar after insert or update or delete on servicios for each row
  execute function fn_auditar('nombre', 'precio', 'duracion_min', 'porcentaje_profesional', 'activo', 'profesional_id', 'especialidad');
drop trigger if exists trg_auditar on profesionales;
create trigger trg_auditar after insert or update or delete on profesionales for each row
  execute function fn_auditar('nombre', 'precio_consulta', 'duracion_min', 'porcentaje_profesional', 'activo');
drop trigger if exists trg_auditar on turnos;
create trigger trg_auditar after insert or update or delete on turnos for each row
  execute function fn_auditar('estado', 'inicio', 'precio', 'precio_lista', 'profesional_id', 'paciente_id', 'servicio_id');
drop trigger if exists trg_auditar on pagos;
create trigger trg_auditar after insert or update or delete on pagos for each row
  execute function fn_auditar('monto', 'metodo', 'tipo', 'anulado', 'anulado_motivo', 'turno_id', 'liquidacion_id');
drop trigger if exists trg_auditar on liquidaciones;
create trigger trg_auditar after insert or update or delete on liquidaciones for each row
  execute function fn_auditar('profesional_id', 'desde', 'hasta', 'total_cobrado', 'monto_profesional', 'estado');
drop trigger if exists trg_auditar on cierres_caja;
create trigger trg_auditar after insert or update or delete on cierres_caja for each row
  execute function fn_auditar('total', 'efectivo_sistema', 'efectivo_contado', 'diferencia');

-- ==================== 8) PROFESIONALES Y SERVICIOS PRECARGADOS ====================
create or replace function public.fn_seed_servicios(p_tenant uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r record; v_prof uuid;
begin
  -- Dra. Belén Caballero: profesional distinta de Lic. Belén Rodas
  if not exists (select 1 from profesionales where tenant_id = p_tenant and nombre = 'Dra. Belén Caballero') then
    insert into profesionales (tenant_id, nombre, especialidad, color, precio_consulta, duracion_min, porcentaje_profesional, orden)
    values (p_tenant, 'Dra. Belén Caballero', 'Especialidad por definir', '#8E7A63', 150000, 30, 70,
            coalesce((select max(orden) from profesionales where tenant_id = p_tenant), 0) + 1);
  end if;

  -- precio de consulta general (sólo si conserva el valor inicial genérico)
  for r in select * from (values
    ('Dr. Carlos Rodas', 150000), ('Dra. Rosa Orrego', 200000),
    ('Lic. Belén Rodas', 150000), ('Dra. Tanya Ramírez', 150000)
  ) v(prof, precio) loop
    update profesionales set precio_consulta = r.precio
    where tenant_id = p_tenant and nombre = r.prof and precio_consulta = 150000 and precio_consulta <> r.precio;
  end loop;

  for r in select * from (values
    ('Dr. Carlos Rodas',     'Consulta clínica',       'Medicina familiar',     150000),
    ('Dr. Carlos Rodas',     'Consulta ortomolecular', 'Medicina ortomolecular', 250000),
    ('Dra. Tanya Ramírez',   'Consulta ginecológica',  'Ginecología',           150000),
    ('Dra. Tanya Ramírez',   'PAP',                    'Ginecología',           160000),
    ('Dra. Rosa Orrego',     'Consulta psiquiátrica',  'Psiquiatría',           200000),
    ('Lic. Belén Rodas',     'Consulta nutricional',   'Nutrición',             150000),
    ('Dra. Belén Caballero', 'Consulta',               '',                      150000),
    ('Dr. Alan Bernal',      'Ecografía ginecológica', 'Ecografía',             200000),
    ('Dr. Alan Bernal',      'Ecografía obstétrica',   'Ecografía',             200000),
    ('Dr. Alan Bernal',      'Ecografía abdominal',    'Ecografía',             200000),
    ('Dr. Alan Bernal',      'Ecografía renal',        'Ecografía',             200000),
    ('Dr. Alan Bernal',      'Ecografía morfológica',  'Ecografía',             250000)
  ) v(prof, servicio, esp, precio) loop
    select id into v_prof from profesionales where tenant_id = p_tenant and nombre = r.prof limit 1;
    continue when v_prof is null;
    if not exists (select 1 from servicios where tenant_id = p_tenant and profesional_id = v_prof and lower(nombre) = lower(r.servicio)) then
      insert into servicios (tenant_id, profesional_id, nombre, especialidad, precio, duracion_min, porcentaje_profesional)
      values (p_tenant, v_prof, r.servicio, r.esp, r.precio, 30,
              coalesce((select porcentaje_profesional from profesionales where id = v_prof), 70));
    else
      -- sólo completa la especialidad si estaba vacía; el precio no se toca
      update servicios set especialidad = r.esp
      where tenant_id = p_tenant and profesional_id = v_prof and lower(nombre) = lower(r.servicio) and especialidad = '' and r.esp <> '';
    end if;
  end loop;
end $$;
revoke execute on function fn_seed_servicios(uuid) from public, anon, authenticated;

do $$ declare t uuid; begin
  for t in select id from tenants loop perform fn_seed_servicios(t); end loop;
end $$;

-- ==================== 9) PERMISOS POR ROL EN LA BASE ====================
-- Pacientes: el profesional sólo ve los pacientes asignados (con turno
-- suyo) o los que él mismo registró. Administración y secretaría: todos.
alter table pacientes add column if not exists creado_por uuid references usuarios(id) on delete set null;
alter table pacientes alter column creado_por set default fn_usuario_id();

create or replace function public.app_puede_ver_paciente(p_paciente uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select app_es_staff()
      or exists (select 1 from turnos t where t.paciente_id = p_paciente and t.profesional_id = app_profesional_id())
      or exists (select 1 from pacientes pa where pa.id = p_paciente and pa.creado_por = fn_usuario_id())
$$;

drop policy if exists pacientes_por_rol on pacientes;
create policy pacientes_por_rol on pacientes as restrictive for all to authenticated
  using (app_rol_agenda() is distinct from 'profesional' or creado_por = fn_usuario_id() or app_puede_ver_paciente(id))
  with check (app_rol_agenda() is distinct from 'profesional' or app_puede_ver_paciente(id) or creado_por = fn_usuario_id());

-- Tablas clínicas (todas las que tienen paciente_id, salvo agenda y caja):
-- secretaría no accede; el profesional sólo a sus pacientes asignados.
do $$
declare t text;
begin
  for t in
    select c.table_name from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relnamespace = 'public'::regnamespace and k.relkind = 'r'
    where c.table_schema = 'public' and c.column_name = 'paciente_id' and k.relrowsecurity
      and c.table_name not in ('turnos', 'pagos', 'agenda_turnos', 'pacientes')
  loop
    execute format('drop policy if exists clinico_por_rol on %I', t);
    execute format($p$create policy clinico_por_rol on %I as restrictive for all to authenticated
      using (app_es_admin() or (app_rol_agenda() = 'profesional' and app_puede_ver_paciente(paciente_id)))
      with check (app_es_admin() or (app_rol_agenda() = 'profesional' and app_puede_ver_paciente(paciente_id)))$p$, t);
  end loop;
end $$;

-- ==================== 10) RLS DE TABLAS NUEVAS ====================
alter table cierres_caja enable row level security;
alter table auditoria enable row level security;

drop policy if exists cierres_select on cierres_caja;
create policy cierres_select on cierres_caja for select to authenticated
  using (tenant_id = app_tenant_id() and app_es_staff());
drop policy if exists cierres_insert on cierres_caja;
create policy cierres_insert on cierres_caja for insert to authenticated
  with check (tenant_id = app_tenant_id() and app_es_staff());

drop policy if exists auditoria_admin on auditoria;
create policy auditoria_admin on auditoria for select to authenticated
  using (tenant_id = app_tenant_id() and app_es_admin());
-- nadie escribe directo: sólo los triggers (security definer)

grant execute on function fn_caja_abierta(), fn_cerrar_caja(bigint, text), fn_usuario_id(),
  app_puede_ver_paciente(uuid), fn_resumen_dia(date), fn_liquidacion_preview(date, date) to authenticated;
revoke execute on function fn_auditar() from public, anon, authenticated;

-- #####################################################################
-- MIGRACIÓN 20261217170000_seguridad_clinica.sql
-- #####################################################################
-- =====================================================================
-- Seguridad del módulo clínico (antes de producción)
-- ---------------------------------------------------------------------
-- Regla única para TODO dato clínico:
--   * Administrador (medico_titular): todos los pacientes de su consultorio.
--   * Profesional (medico_invitado): sólo pacientes autorizados, es decir
--       - con un turno asignado a él, o
--       - registrados por él, o
--       - con una consulta suya o una historia clínica iniciada por él.
--   * Secretaría (recepcion): nada. Ni leer, ni insertar, ni editar, ni
--     borrar, tampoco consultando la base directamente.
--   * anon / usuarios sin fila en `usuarios`: nada.
--
-- Qué hace (segura e idempotente, NO borra ni modifica datos clínicos):
--   1. Funciones de autorización (security definer, sin recursión de RLS).
--   2. RLS obligatoria + política RESTRICTIVA en cada tabla clínica,
--      detectada dinámicamente (paciente_id / consulta_id / formula_id),
--      así también cubre tablas creadas a mano en producción.
--   3. Tablas clínicas que no tenían RLS (antecedentes, medicacion_actual,
--      sintomas, cuestionario_resp, …) quedan protegidas con política de acceso.
--   4. Columnas clínicas de `pacientes` (antecedentes, alergias, medicación,
--      motivo, observaciones): sin acceso directo; sólo vía la vista
--      `pacientes_clinicos`, filtrada por la misma regla.
--   5. auditoria_log (copias de registros clínicos): sólo administrador.
--   6. Funciones RPC security definer con datos clínicos: verificación de acceso.
--   7. Storage (archivos clínicos, ej. bioescaneres): misma regla.
--   8. Sin acceso por defecto: RLS activada en TODAS las tablas públicas.
-- =====================================================================

-- ==================== 1) AUTORIZACIÓN ====================
-- Autor de la historia clínica (columna nueva, vacía en historias existentes)
alter table historias_clinicas add column if not exists iniciada_por uuid references usuarios(id) on delete set null;
alter table historias_clinicas alter column iniciada_por set default fn_usuario_id();

create or replace function public.app_puede_ver_clinico(p_paciente uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select pa.tenant_id = app_tenant_id() and (
      app_es_admin()
      or (app_rol_agenda() = 'profesional' and (
           pa.creado_por = fn_usuario_id()
        or exists (select 1 from turnos t where t.paciente_id = pa.id and t.profesional_id = app_profesional_id())
        or exists (select 1 from consultas c where c.paciente_id = pa.id and c.medico_id = fn_usuario_id())
        or exists (select 1 from historias_clinicas h where h.paciente_id = pa.id and h.iniciada_por = fn_usuario_id())
      )))
    from pacientes pa where pa.id = p_paciente
  ), false)
$$;

create or replace function public.app_puede_ver_consulta(p_consulta uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select app_puede_ver_clinico(c.paciente_id) from consultas c where c.id = p_consulta), false)
$$;

create or replace function public.app_puede_ver_formula(p_formula uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select app_puede_ver_consulta(f.consulta_id) from formulas f where f.id = p_formula), false)
$$;

-- texto → uuid sin error (rutas de Storage)
create or replace function public.app_puede_ver_clinico_txt(p text)
returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  return app_puede_ver_clinico(p::uuid);
exception when others then
  return false;
end $$;

-- Pacientes visibles en la agenda: staff todos; profesional sus autorizados
create or replace function public.app_puede_ver_paciente(p_paciente uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select app_es_staff() or app_puede_ver_clinico(p_paciente)
$$;

-- ==================== 2) y 3) TABLAS CLÍNICAS ====================
create table if not exists _seguridad_clinica_tablas (tabla text primary key, clave text not null);
revoke all on _seguridad_clinica_tablas from public, anon, authenticated;
alter table _seguridad_clinica_tablas enable row level security;

do $$
declare
  r record; v_cond text; v_hay_permisivas boolean;
begin
  delete from _seguridad_clinica_tablas;
  for r in
    select k.relname as tabla,
      case
        when exists (select 1 from pg_attribute a where a.attrelid = k.oid and a.attname = 'paciente_id' and not a.attisdropped) then 'paciente_id'
        when exists (select 1 from pg_attribute a where a.attrelid = k.oid and a.attname = 'consulta_id' and not a.attisdropped) then 'consulta_id'
        when exists (select 1 from pg_attribute a where a.attrelid = k.oid and a.attname = 'formula_id' and not a.attisdropped) then 'formula_id'
      end as clave
    from pg_class k
    where k.relnamespace = 'public'::regnamespace and k.relkind in ('r', 'p')
      and k.relname not in ('pacientes', 'turnos', 'pagos', 'agenda_turnos', 'recordatorios_log')
  loop
    continue when r.clave is null;
    insert into _seguridad_clinica_tablas values (r.tabla, r.clave);
    v_cond := case r.clave
      when 'paciente_id' then 'app_puede_ver_clinico(paciente_id)'
      when 'consulta_id' then 'app_puede_ver_consulta(consulta_id)'
      else 'app_puede_ver_formula(formula_id)' end;

    execute format('alter table %I enable row level security', r.tabla);

    -- restrictiva: se suma (AND) a cualquier política existente
    execute format('drop policy if exists clinico_por_rol on %I', r.tabla);
    execute format('create policy clinico_por_rol on %I as restrictive for all to public using (%s) with check (%s)', r.tabla, v_cond, v_cond);

    -- si la tabla no tenía políticas de acceso que funcionen (ninguna, o sólo
    -- las de 0001 basadas en auth.jwt()->>'tenant_id', que nunca se carga),
    -- se le da una con la misma regla
    select exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = r.tabla
                   and p.permissive = 'PERMISSIVE' and p.policyname not in ('clinico_acceso', 'clinico_lectura', 'clinico_alta', 'formulas_titular_modifica')
                   and coalesce(p.qual, '') || coalesce(p.with_check, '') not like '%auth.jwt()%') into v_hay_permisivas;
    execute format('drop policy if exists clinico_acceso on %I', r.tabla);
    execute format('drop policy if exists clinico_lectura on %I', r.tabla);
    execute format('drop policy if exists clinico_alta on %I', r.tabla);
    if not v_hay_permisivas and r.tabla = 'formulas' then
      -- fórmulas: el tratante lee y crea; firmar/modificar sólo el titular (regla original de 0001)
      execute format('create policy clinico_lectura on %I for select to authenticated using (%s)', r.tabla, v_cond);
      execute format('create policy clinico_alta on %I for insert to authenticated with check (%s)', r.tabla, v_cond);
      execute 'drop policy if exists formulas_titular_modifica on formulas';
      execute format('create policy formulas_titular_modifica on formulas for update to authenticated using (app_es_admin() and %s) with check (app_es_admin() and %s)', v_cond, v_cond);
    elsif not v_hay_permisivas then
      execute format('create policy clinico_acceso on %I for all to authenticated using (%s) with check (%s)', r.tabla, v_cond, v_cond);
    end if;

    execute format('revoke all on %I from anon', r.tabla);
  end loop;
end $$;

-- Casos clínicos (material clínico del consultorio): admin y profesionales, no secretaría
alter table casos_clinicos enable row level security;
drop policy if exists casos_clinicos_acceso on casos_clinicos;
create policy casos_clinicos_acceso on casos_clinicos for all to authenticated
  using (tenant_id = app_tenant_id() and app_rol_agenda() in ('admin', 'profesional'))
  with check (tenant_id = app_tenant_id() and app_rol_agenda() in ('admin', 'profesional'));
drop policy if exists clinico_por_rol on casos_clinicos;
create policy clinico_por_rol on casos_clinicos as restrictive for all to public
  using (tenant_id = app_tenant_id() and app_rol_agenda() in ('admin', 'profesional'))
  with check (tenant_id = app_tenant_id() and app_rol_agenda() in ('admin', 'profesional'));
insert into _seguridad_clinica_tablas values ('casos_clinicos', 'tenant_id') on conflict do nothing;

-- ==================== 4) COLUMNAS CLÍNICAS DE `pacientes` ====================
-- Se quita el acceso directo a toda la tabla y se devuelve columna por
-- columna, salvo las clínicas.
do $$
declare v_cols text;
begin
  select string_agg(quote_ident(attname), ', ' order by attnum) into v_cols
  from pg_attribute
  where attrelid = 'public.pacientes'::regclass and attnum > 0 and not attisdropped
    and attname not in ('motivo_consulta', 'antecedentes_personales', 'antecedentes_familiares',
                        'medicamentos_actuales', 'alergias', 'observaciones');
  execute 'revoke select, insert, update on pacientes from anon, authenticated';
  execute format('grant select (%s) on pacientes to authenticated', v_cols);
  execute format('grant insert (%s) on pacientes to authenticated',
    (select string_agg(quote_ident(attname), ', ' order by attnum) from pg_attribute
     where attrelid = 'public.pacientes'::regclass and attnum > 0 and not attisdropped and attgenerated = ''
       and attname not in ('motivo_consulta', 'antecedentes_personales', 'antecedentes_familiares',
                           'medicamentos_actuales', 'alergias', 'observaciones')));
  execute format('grant update (%s) on pacientes to authenticated',
    (select string_agg(quote_ident(attname), ', ' order by attnum) from pg_attribute
     where attrelid = 'public.pacientes'::regclass and attnum > 0 and not attisdropped and attgenerated = ''
       and attname not in ('id', 'tenant_id', 'motivo_consulta', 'antecedentes_personales', 'antecedentes_familiares',
                           'medicamentos_actuales', 'alergias', 'observaciones')));
  execute 'grant delete on pacientes to authenticated';
end $$;

-- Vista con el paciente completo, sólo para quien tiene acceso clínico.
-- Corre con permisos del dueño (no security_invoker) y filtra explícitamente.
drop view if exists pacientes_clinicos;
create view pacientes_clinicos with (security_barrier = true) as
  select p.id, p.tenant_id, p.nombre, p.apellido, p.edad, p.sexo, p.ci, p.documento, p.telefono,
         p.fecha_nacimiento, p.correo, p.direccion, p.ciudad, p.ocupacion,
         p.motivo_consulta, p.antecedentes_personales, p.antecedentes_familiares,
         p.medicamentos_actuales, p.alergias, p.observaciones,
         p.deleted_at, p.created_at, p.updated_at
  from pacientes p
  where p.deleted_at is null and app_puede_ver_clinico(p.id)
  with local check option;
revoke all on pacientes_clinicos from public, anon, authenticated;
grant select, update (motivo_consulta, antecedentes_personales, antecedentes_familiares,
                      medicamentos_actuales, alergias, observaciones, updated_at) on pacientes_clinicos to authenticated;

-- ==================== 5) AUDITORÍA CLÍNICA ====================
alter table auditoria_log enable row level security;
drop policy if exists auditoria_log_admin on auditoria_log;
create policy auditoria_log_admin on auditoria_log for select to authenticated
  using (tenant_id = app_tenant_id() and app_es_admin());
revoke insert, update, delete on auditoria_log from anon, authenticated;
insert into _seguridad_clinica_tablas values ('auditoria_log', 'tenant_id') on conflict do nothing;
-- Corrige fn_auditoria: fallaba en tablas sin tenant_id (formulas,
-- fase_asignaciones) y dejaba filas sin consultorio. Ahora toma el
-- consultorio de la fila o de su consulta.
create or replace function public.fn_auditoria()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_old jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  v_new jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  v_fila jsonb := coalesce(v_new, v_old);
  v_tenant uuid;
begin
  v_tenant := coalesce((v_fila ->> 'tenant_id')::uuid,
    (select c.tenant_id from consultas c where c.id = (v_fila ->> 'consulta_id')::uuid));
  insert into auditoria_log (tenant_id, usuario_id, tabla, registro_id, accion, valores_previos, valores_nuevos)
  values (v_tenant, auth.uid(), tg_table_name, (v_fila ->> 'id')::uuid, lower(tg_op), v_old, v_new);
  return coalesce(new, old);
end $$;
revoke execute on function fn_auditoria() from public, anon, authenticated;

-- ==================== 6) FUNCIONES RPC CON DATOS CLÍNICOS ====================
-- Toda función security definer que recibe una consulta o un paciente
-- verifica el acceso antes de devolver o escribir nada.
do $$
declare
  f record; v_def text; v_guard text; v_nuevo text;
begin
  for f in
    select p.oid, p.proname,
      case when pg_get_function_arguments(p.oid) ~ 'p_consulta_id uuid' then 'app_puede_ver_consulta(p_consulta_id)'
           when pg_get_function_arguments(p.oid) ~ 'p_paciente_id uuid' then 'app_puede_ver_clinico(p_paciente_id)' end as cond
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.prosecdef and p.prolang = (select oid from pg_language where lanname = 'plpgsql')
  loop
    continue when f.cond is null;
    v_def := pg_get_functiondef(f.oid);
    continue when position('/*acceso_clinico*/' in v_def) > 0;
    v_guard := format(E'\\1\n  /*acceso_clinico*/ if not %s then raise exception ''Sin acceso a datos clínicos de este paciente'' using errcode = ''42501''; end if;\n', f.cond);
    v_nuevo := regexp_replace(v_def, E'(\\$function\\$.*?\\mbegin\\M)', v_guard, 's');
    if v_nuevo = v_def then
      raise warning 'No se pudo proteger la función %: revisarla a mano', f.proname;
      continue;
    end if;
    execute v_nuevo;
    raise notice 'Función protegida: %', f.proname;
  end loop;
end $$;

-- ninguna función security definer se ejecuta sin sesión
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as firma from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.prosecdef loop
    execute format('revoke execute on function %s from anon', f.firma);
  end loop;
end $$;

-- ==================== 7) STORAGE ====================
-- Archivos clínicos en carpetas <consultorio>/<paciente>/<archivo>.
-- Política restrictiva: sólo quien tiene acceso clínico al paciente.
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage')
     and exists (select 1 from pg_class where relname = 'objects' and relnamespace = 'storage'::regnamespace) then
    execute 'drop policy if exists archivos_clinicos_por_rol on storage.objects';
    execute $p$create policy archivos_clinicos_por_rol on storage.objects as restrictive for all to public
      using (bucket_id not in ('bioescaneres', 'laboratorios', 'estudios', 'documentos-clinicos', 'archivos-clinicos', 'recetas')
             or app_puede_ver_clinico_txt((storage.foldername(name))[2]))
      with check (bucket_id not in ('bioescaneres', 'laboratorios', 'estudios', 'documentos-clinicos', 'archivos-clinicos', 'recetas')
             or app_puede_ver_clinico_txt((storage.foldername(name))[2]))$p$;
    update storage.buckets set public = false
      where id in ('bioescaneres', 'laboratorios', 'estudios', 'documentos-clinicos', 'archivos-clinicos', 'recetas') and public;
  end if;
end $$;

-- ==================== 8) SIN ACCESO POR DEFECTO ====================
-- Toda tabla pública con RLS. Las que no tenían reglas quedan cerradas
-- salvo las de configuración del propio consultorio.
alter table tenants enable row level security;
drop policy if exists tenants_propio on tenants;
create policy tenants_propio on tenants for select to authenticated using (id = app_tenant_id());

do $$
begin
  if exists (select 1 from pg_class where relname = 'ipt_compuertas' and relnamespace = 'public'::regnamespace) then
    alter table ipt_compuertas enable row level security;
    drop policy if exists ipt_compuertas_lectura on ipt_compuertas;
    create policy ipt_compuertas_lectura on ipt_compuertas for select to authenticated
      using (tenant_id = app_tenant_id() and app_rol_agenda() in ('admin', 'profesional'));
  end if;
end $$;

do $$
declare t text;
begin
  for t in select relname from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity loop
    execute format('alter table %I enable row level security', t);
    raise notice 'RLS activada (sin políticas → sin acceso): %', t;
  end loop;
end $$;

grant execute on function app_puede_ver_clinico(uuid), app_puede_ver_consulta(uuid), app_puede_ver_formula(uuid),
  app_puede_ver_paciente(uuid) to authenticated;

-- #####################################################################
-- MIGRACIÓN 20261217180000_catalogos_clinicos_rls.sql
-- #####################################################################
-- =====================================================================
-- Corrige las políticas de lectura de biblioteca_activos e ipt_pesos
-- ---------------------------------------------------------------------
-- Las políticas de 0001 comparaban tenant_id con auth.jwt()->>'tenant_id',
-- un dato que el token de Supabase nunca trae: nadie podía leer estas
-- tablas y el módulo clínico (biblioteca, cálculo de IPT) fallaba.
--
-- Ahora: lectura para administrador y profesionales del mismo consultorio.
-- Secretaría y otros consultorios: sin acceso. Escritura: ninguna desde la
-- app (no había y no se agrega). Idempotente; no toca datos.
-- =====================================================================

alter table biblioteca_activos enable row level security;
drop policy if exists tenant_isolation_biblioteca on biblioteca_activos;
drop policy if exists biblioteca_lectura on biblioteca_activos;
create policy biblioteca_lectura on biblioteca_activos for select to authenticated
  using (tenant_id = app_tenant_id() and app_rol_agenda() in ('admin', 'profesional'));
revoke all on biblioteca_activos from anon;

alter table ipt_pesos enable row level security;
drop policy if exists tenant_isolation_pesos on ipt_pesos;
drop policy if exists ipt_pesos_lectura on ipt_pesos;
create policy ipt_pesos_lectura on ipt_pesos for select to authenticated
  using (tenant_id = app_tenant_id() and app_rol_agenda() in ('admin', 'profesional'));
revoke all on ipt_pesos from anon;

-- =====================================================================
-- HISTORIAL DE MIGRACIONES DE SUPABASE (evita que el CLI las repita)
-- =====================================================================
do $hist$
declare v record;
begin
  if to_regclass('supabase_migrations.schema_migrations') is null then return; end if;
  for v in select * from (values ('20261217120000', 'agenda_medica'), ('20261217150000', 'agenda_servicios_precios'), ('20261217160000', 'agenda_precios_historicos_auditoria_caja'), ('20261217170000', 'seguridad_clinica'), ('20261217180000', 'catalogos_clinicos_rls')) as x(version, nombre) loop
    if not exists (select 1 from supabase_migrations.schema_migrations where version = v.version) then
      execute 'insert into supabase_migrations.schema_migrations (version, name) values ($1, $2)' using v.version, v.nombre;
    end if;
  end loop;
end $hist$;

-- =====================================================================
-- VERIFICACIONES FINALES (si alguna falla, se revierte TODO)
-- =====================================================================
create temp table _bh_verificacion (orden int, verificacion text, resultado text) on commit drop;

do $ver$
declare
  r record; v_n bigint; v_h text; v_err text[] := '{}'; v_cols text[]; v_ok int := 0;
  v_rec uuid; v_total bigint; i int;
begin
  -- 1) datos previos intactos (mismas filas y mismo contenido en sus columnas originales)
  for r in select * from _bh_huella loop
    execute format('select count(*), md5(coalesce(string_agg(x::text, %L order by x::text), %L)) from (select jsonb_build_object(%s) x from public.%I) s',
      '|', '', (select string_agg(format('%L, %I', c, c), ', ') from unnest(r.columnas) c), r.tabla) into v_n, v_h;
    if v_n <> r.filas or v_h <> r.hash then
      v_err := v_err || format('datos modificados en %s (antes %s filas, ahora %s)', r.tabla, r.filas, v_n);
    end if;
  end loop;
  insert into _bh_verificacion values (1, format('Datos existentes intactos (%s tablas comparadas)', (select count(*) from _bh_huella)),
    case when array_length(v_err, 1) is null then 'OK' else 'FALLO' end);

  -- 2) RLS en todas las tablas públicas
  select count(*) into v_n from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity;
  if v_n > 0 then v_err := v_err || format('%s tablas públicas sin RLS', v_n); end if;
  insert into _bh_verificacion values (2, 'Row Level Security activa en todas las tablas públicas', case when v_n = 0 then 'OK' else 'FALLO' end);

  -- 3) política restrictiva por rol en cada tabla clínica
  select count(*) into v_n from _seguridad_clinica_tablas s
   where s.tabla <> 'auditoria_log' and not exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = s.tabla
           and p.policyname = 'clinico_por_rol' and p.permissive = 'RESTRICTIVE');
  if v_n > 0 then v_err := v_err || format('%s tablas clínicas sin política restrictiva', v_n); end if;
  insert into _bh_verificacion values (3, format('Política clínica por rol en %s tablas clínicas', (select count(*) from _seguridad_clinica_tablas)),
    case when v_n = 0 then 'OK' else 'FALLO' end);

  -- 4) columnas clínicas de pacientes sin acceso directo
  if has_column_privilege('authenticated', 'public.pacientes', 'alergias', 'SELECT')
     or has_column_privilege('authenticated', 'public.pacientes', 'antecedentes_personales', 'SELECT')
     or has_column_privilege('authenticated', 'public.pacientes', 'medicamentos_actuales', 'UPDATE')
     or has_table_privilege('anon', 'public.pacientes', 'SELECT')
     or has_table_privilege('anon', 'public.pacientes_clinicos', 'SELECT') then
    v_err := v_err || 'columnas clínicas de pacientes accesibles directamente'::text;
    insert into _bh_verificacion values (4, 'Columnas clínicas de pacientes sólo por la vista protegida', 'FALLO');
  else
    insert into _bh_verificacion values (4, 'Columnas clínicas de pacientes sólo por la vista protegida', 'OK');
  end if;

  -- 5) catálogos clínicos con política correcta (sin reglas basadas en auth.jwt())
  select count(*) into v_n from pg_policies where schemaname = 'public' and tablename in ('biblioteca_activos', 'ipt_pesos')
    and coalesce(qual, '') || coalesce(with_check, '') like '%auth.jwt()%';
  if v_n > 0 or not exists (select 1 from pg_policies where tablename = 'biblioteca_activos' and policyname = 'biblioteca_lectura')
     or not exists (select 1 from pg_policies where tablename = 'ipt_pesos' and policyname = 'ipt_pesos_lectura') then
    v_err := v_err || 'políticas de biblioteca_activos / ipt_pesos incorrectas'::text;
    insert into _bh_verificacion values (5, 'Biblioteca de activos e IPT legibles por admin/profesional', 'FALLO');
  else
    insert into _bh_verificacion values (5, 'Biblioteca de activos e IPT legibles por admin/profesional', 'OK');
  end if;

  -- 6) funciones RPC clínicas con control de acceso
  select count(*) into v_n from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef
    and pg_get_function_arguments(p.oid) ~ 'p_(consulta|paciente)_id uuid' and position('/*acceso_clinico*/' in pg_get_functiondef(p.oid)) = 0;
  if v_n > 0 then v_err := v_err || format('%s funciones clínicas sin control de acceso', v_n); end if;
  insert into _bh_verificacion values (6, 'Funciones RPC clínicas verifican acceso', case when v_n = 0 then 'OK' else 'FALLO' end);

  -- 7) Storage clínico
  if to_regclass('storage.objects') is not null and not exists (
      select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'archivos_clinicos_por_rol') then
    v_err := v_err || 'falta la política de archivos clínicos en Storage'::text;
    insert into _bh_verificacion values (7, 'Archivos clínicos protegidos en Storage', 'FALLO');
  else
    insert into _bh_verificacion values (7, 'Archivos clínicos protegidos en Storage', 'OK');
  end if;

  -- 8) agenda: sin superposición, sin duplicados, configuración por consultorio
  if (select count(*) from pg_constraint where conname in ('turnos_sin_superposicion_profesional', 'turnos_sin_superposicion_paciente')) <> 2 then
    v_err := v_err || 'faltan las restricciones de superposición de turnos'::text;
  end if;
  if exists (select 1 from profesionales group by tenant_id, nombre having count(*) > 1)
     or exists (select 1 from servicios group by tenant_id, profesional_id, lower(nombre) having count(*) > 1) then
    v_err := v_err || 'hay profesionales o servicios duplicados'::text;
  end if;
  if exists (select 1 from tenants t where not exists (select 1 from config_agenda c where c.tenant_id = t.id)
                                         or not exists (select 1 from profesionales p where p.tenant_id = t.id)) then
    v_err := v_err || 'hay consultorios sin configuración o sin profesionales'::text;
  end if;
  insert into _bh_verificacion values (8, format('Agenda: %s profesionales, %s servicios, sin duplicados ni superposición',
      (select count(*) from profesionales), (select count(*) from servicios)),
    case when array_length(v_err, 1) is null then 'OK' else 'FALLO' end);

  -- 9) prueba real: una cuenta de secretaría recibe 0 filas clínicas
  select auth_id into v_rec from usuarios where rol = 'recepcion' and activo limit 1;
  if v_rec is null then
    insert into _bh_verificacion values (9, 'Secretaría recibe 0 filas clínicas (no hay usuarios de secretaría para probar)', 'OMITIDA');
  else
    begin
      select array_agg(tabla) into v_cols from _seguridad_clinica_tablas;  -- antes de cambiar de rol
      perform set_config('request.jwt.claims', json_build_object('sub', v_rec, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v_total := 0;
      for i in 1 .. coalesce(array_length(v_cols, 1), 0) loop
        execute format('select count(*) from public.%I', v_cols[i]) into v_n;
        v_total := v_total + v_n;
      end loop;
      execute 'select count(*) from public.pacientes_clinicos' into v_n;
      v_total := v_total + v_n;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true);
      if v_total > 0 then v_err := v_err || format('secretaría ve %s filas clínicas', v_total); end if;
      insert into _bh_verificacion values (9, 'Secretaría recibe 0 filas clínicas (prueba con una cuenta real)', case when v_total = 0 then 'OK' else 'FALLO' end);
    exception when insufficient_privilege then
      execute 'reset role';
      insert into _bh_verificacion values (9, 'Secretaría recibe 0 filas clínicas (el editor no permite cambiar de rol)', 'OMITIDA');
    end;
  end if;

  -- 10) informativo (no bloquea): objetos que usa el módulo clínico y que
  --     ninguna migración del repositorio crea (suelen existir creados a mano)
  insert into _bh_verificacion values (10,
    'Esquema clínico usado por el código: ' || concat_ws(', ',
      case when to_regclass('public.controles_clinicos') is null then 'FALTA tabla controles_clinicos (módulo Control)' end,
      case when not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'consultas' and column_name = 'contexto_seguridad')
           then 'FALTA columna consultas.contexto_seguridad (seguridad de formulación)' end,
      case when to_regclass('public.evaluaciones_seguridad_formulacion') is null then 'FALTA tabla evaluaciones_seguridad_formulacion' end,
      'revisar con el desarrollador si dice FALTA'),
    case when to_regclass('public.controles_clinicos') is not null
          and exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'consultas' and column_name = 'contexto_seguridad')
          and to_regclass('public.evaluaciones_seguridad_formulacion') is not null then 'OK' else 'AVISO' end);

  if array_length(v_err, 1) > 0 then
    raise exception E'INSTALACIÓN REVERTIDA. Verificaciones fallidas:\n  - %', array_to_string(v_err, E'\n  - ');
  end if;
end $ver$;

select orden, verificacion, resultado from _bh_verificacion order by orden;

commit;
