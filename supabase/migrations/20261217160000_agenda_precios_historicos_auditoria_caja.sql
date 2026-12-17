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
