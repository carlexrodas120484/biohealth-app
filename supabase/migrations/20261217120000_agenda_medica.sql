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
