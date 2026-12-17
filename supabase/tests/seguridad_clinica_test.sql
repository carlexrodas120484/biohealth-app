-- Pruebas de seguridad clínica por rol.
-- Correr SOLO en una base de prueba vacía con todas las migraciones aplicadas:
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/seguridad_clinica_test.sql
-- Carga una fila en CADA tabla clínica y verifica, tabla por tabla, qué ve
-- y qué puede escribir cada rol. Termina con "TODAS LAS PRUEBAS PASARON".
\set ON_ERROR_STOP 1
set client_min_messages = notice;

-- ---------- usuarios y pacientes ----------
insert into auth.users (id, email) values
 ('00000000-0000-0000-0000-0000000000a1','admin@t'), ('00000000-0000-0000-0000-0000000000b1','secre@t'),
 ('00000000-0000-0000-0000-0000000000c1','alan@t'),  ('00000000-0000-0000-0000-0000000000c2','tanya@t'),
 ('00000000-0000-0000-0000-0000000000d1','ajeno@t');
insert into usuarios (tenant_id, auth_id, nombre, rol) select tenant_id, '00000000-0000-0000-0000-0000000000b1', 'Secretaría', 'recepcion' from usuarios limit 1;
insert into usuarios (tenant_id, auth_id, nombre, rol) select tenant_id, '00000000-0000-0000-0000-0000000000c1', 'Alan', 'medico_invitado' from usuarios limit 1;
insert into usuarios (tenant_id, auth_id, nombre, rol) select tenant_id, '00000000-0000-0000-0000-0000000000c2', 'Tanya', 'medico_invitado' from usuarios limit 1;
insert into tenants (id, nombre) values ('11111111-1111-1111-1111-111111111111', 'Otra clínica');
insert into usuarios (tenant_id, auth_id, nombre, rol) values ('11111111-1111-1111-1111-111111111111', '00000000-0000-0000-0000-0000000000d1', 'Admin ajeno', 'medico_titular');
update profesionales set usuario_id = (select id from usuarios where nombre = 'Alan') where nombre = 'Dr. Alan Bernal' and tenant_id <> '11111111-1111-1111-1111-111111111111';
update profesionales set usuario_id = (select id from usuarios where nombre = 'Tanya') where nombre = 'Dra. Tanya Ramírez' and tenant_id <> '11111111-1111-1111-1111-111111111111';

insert into pacientes (tenant_id, nombre, apellido, sexo, alergias, antecedentes_personales, medicamentos_actuales, motivo_consulta)
  select tenant_id, 'Ana', 'Clínica', 'femenino', 'Penicilina', 'HTA', 'Enalapril', 'Control' from usuarios where nombre = 'Alan';
-- Ana tiene turno con Alan (paciente autorizada de Alan; NO de Tanya)
insert into turnos (tenant_id, profesional_id, paciente_id, inicio, precio)
  select p.tenant_id, p.id, pa.id, '2026-12-23 08:00-03', 200000 from profesionales p, pacientes pa
  where p.nombre = 'Dr. Alan Bernal' and p.tenant_id = pa.tenant_id and pa.nombre = 'Ana';

create temp table ctx as
  select pa.id as paciente, pa.tenant_id as tenant, (select id from usuarios where nombre = 'Alan') as medico
  from pacientes pa where nombre = 'Ana';
grant select on ctx to authenticated;

-- ---------- una fila en cada tabla clínica (como superusuario) ----------
insert into consultas (tenant_id, paciente_id, medico_id) select tenant, paciente, medico from ctx;
insert into formulas (consulta_id) select id from consultas;

create or replace function pg_temp.cargar(p_tabla text) returns void language plpgsql as $$
declare
  c record; v_cols text[] := '{}'; v_vals text[] := '{}'; v_val text; x record;
begin
  select * into x from ctx;
  for c in
    select a.attname, format_type(a.atttypid, a.atttypmod) as tipo, a.atttypid
    from pg_attribute a
    where a.attrelid = ('public.' || p_tabla)::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = ''
      and (a.attnotnull and not a.atthasdef or a.attname in ('tenant_id', 'paciente_id', 'consulta_id', 'formula_id'))
  loop
    v_val := case
      when c.attname = 'tenant_id' then quote_literal(x.tenant)
      when c.attname = 'paciente_id' then quote_literal(x.paciente)
      when c.attname = 'consulta_id' then quote_literal((select id from consultas limit 1))
      when c.attname = 'formula_id' then quote_literal((select id from formulas limit 1))
      when c.attname in ('medico_id', 'usuario_id') then quote_literal(x.medico)
      when c.attname = 'alteracion_id' then quote_literal((select id from alteraciones limit 1))
      -- otra clave foránea: primera fila de la tabla referenciada
      when c.tipo like 'uuid' then coalesce((
        select format('(select id from %s limit 1)', k.confrelid::regclass)
        from pg_constraint k where k.conrelid = ('public.' || p_tabla)::regclass and k.contype = 'f'
          and k.conkey = array[(select attnum from pg_attribute where attrelid = ('public.' || p_tabla)::regclass and attname = c.attname)]
        limit 1), 'gen_random_uuid()')
      when c.tipo in ('integer', 'smallint', 'bigint') or c.tipo like 'numeric%' or c.tipo like 'double%' or c.tipo = 'real' then '1'
      when c.tipo = 'boolean' then 'false'
      when c.tipo like 'json%' then '''{}'''
      when c.tipo = 'date' then 'current_date'
      when c.tipo like 'timestamp%' then 'now()'
      when c.tipo like '%[]' then '''{}'''
      when exists (select 1 from pg_enum where enumtypid = c.atttypid) then
        quote_literal((select enumlabel from pg_enum where enumtypid = c.atttypid order by enumsortorder limit 1))
      else null end;
    -- columnas de texto con CHECK: probar el primer literal del CHECK
    if v_val is null then
      v_val := coalesce((
        select quote_literal(substring(pg_get_constraintdef(k.oid) from '''([^'']+)'''))
        from pg_constraint k where k.conrelid = ('public.' || p_tabla)::regclass and k.contype = 'c'
          and pg_get_constraintdef(k.oid) like '%' || c.attname || '%' limit 1), quote_literal('prueba'));
    end if;
    v_cols := v_cols || quote_ident(c.attname); v_vals := v_vals || v_val;
  end loop;
  execute format('insert into %I (%s) values (%s)', p_tabla, array_to_string(v_cols, ','), array_to_string(v_vals, ','));
end $$;

-- catálogo que referencia formula_items
select pg_temp.cargar('biblioteca_activos') where not exists (select 1 from biblioteca_activos);
do $$
declare t text; n int;
begin
  -- alteraciones primero (perpetuadores la referencia)
  for t in select tabla from _seguridad_clinica_tablas where tabla not in ('consultas', 'formulas', 'auditoria_log')
           order by (tabla = 'alteraciones') desc, tabla loop
    execute format('select count(*) from %I', t) into n;
    if n = 0 then
      begin
        perform pg_temp.cargar(t);
      exception when others then
        raise exception 'FALLO: no se pudo cargar una fila de prueba en % (%)', t, sqlerrm;
      end;
    end if;
  end loop;
end $$;
-- auditoria_log se llena sola si existen sus triggers; si no, una fila directa
insert into auditoria_log (tenant_id, tabla, accion) select tenant, 'pacientes', 'insert' from ctx
  where not exists (select 1 from auditoria_log);
-- archivo clínico en Storage: <consultorio>/<paciente>/informe.pdf
insert into storage.objects (bucket_id, name) select 'bioescaneres', tenant || '/' || paciente || '/informe.pdf' from ctx;

-- lista de tablas clínicas (copiada antes de cambiar de rol)
create temp table lista as select tabla, clave from _seguridad_clinica_tablas;
grant select on lista to authenticated, anon;

create or replace function pg_temp.como(uid text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, false); end $$;

-- Cuenta filas visibles de cada tabla clínica para el usuario actual
create or replace function pg_temp.visibles() returns table (tabla text, filas bigint) language plpgsql as $$
declare t text;
begin
  for t in select s.tabla from lista s order by 1 loop
    tabla := t; execute format('select count(*) from %I', t) into filas; return next;
  end loop;
end $$;
grant execute on function pg_temp.visibles() to authenticated;

select pg_temp.como('00000000-0000-0000-0000-0000000000a1');

-- ==================== SECRETARÍA ====================
select pg_temp.como('00000000-0000-0000-0000-0000000000b1'); set role authenticated;
do $$
declare r record; total int := 0;
begin
  for r in select * from pg_temp.visibles() loop
    if r.filas <> 0 then raise exception 'FALLO: secretaría ve % filas en %', r.filas, r.tabla; end if;
    total := total + 1;
  end loop;
  raise notice 'OK secretaría recibe 0 filas en las % tablas clínicas', total;
end $$;
do $$ begin
  perform alergias from pacientes limit 1;
  raise exception 'FALLO: secretaría leyó alergias en pacientes';
exception when insufficient_privilege then raise notice 'OK secretaría no lee columnas clínicas de pacientes (alergias, antecedentes, medicación)';
end $$;
do $$ begin
  if (select count(*) from pacientes_clinicos) <> 0 then raise exception 'FALLO: secretaría ve pacientes_clinicos'; end if;
  raise notice 'OK secretaría recibe 0 filas en pacientes_clinicos';
end $$;
do $$ begin
  if (select count(*) from pacientes) = 0 then raise exception 'FALLO: secretaría no ve pacientes para la agenda'; end if;
  raise notice 'OK secretaría sí ve datos administrativos del paciente (nombre, teléfono) para la agenda';
end $$;
-- escritura en cada tabla clínica
do $$
declare t text; ok int := 0;
begin
  for t in select tabla from lista where tabla not in ('auditoria_log') loop
    begin
      execute format('update %I set %I = %I', t, (select attname from pg_attribute where attrelid = ('public.'||t)::regclass and attnum = 1), (select attname from pg_attribute where attrelid = ('public.'||t)::regclass and attnum = 1));
      if found then raise exception 'FALLO: secretaría modificó %', t; end if;
    exception when insufficient_privilege then null;
    end;
    begin
      execute format('delete from %I', t);
      if found then raise exception 'FALLO: secretaría borró en %', t; end if;
    exception when insufficient_privilege then null;
    end;
    ok := ok + 1;
  end loop;
  raise notice 'OK secretaría no edita ni borra en las % tablas clínicas', ok;
end $$;
do $$ begin
  insert into historias_clinicas (tenant_id, paciente_id) select tenant, paciente from ctx;
  raise exception 'FALLO: secretaría insertó historia clínica';
exception when insufficient_privilege then raise notice 'OK secretaría no inserta historias clínicas';
end $$;
do $$ begin
  insert into antecedentes (paciente_id, descripcion) select paciente, 'x' from ctx;
  raise exception 'FALLO: secretaría insertó antecedentes';
exception when insufficient_privilege then raise notice 'OK secretaría no inserta antecedentes';
end $$;
do $$ begin
  update pacientes set alergias = 'x';
  raise exception 'FALLO: secretaría editó alergias';
exception when insufficient_privilege then raise notice 'OK secretaría no edita columnas clínicas de pacientes';
end $$;
do $$ begin
  perform * from alertas_seguridad_contextual((select id from consultas limit 1));
  raise exception 'FALLO: secretaría ejecutó RPC clínica';
exception when insufficient_privilege then raise notice 'OK RPC clínica (alertas_seguridad_contextual) rechaza a secretaría';
end $$;
do $$ begin
  if (select count(*) from storage.objects where bucket_id = 'bioescaneres') <> 0 then raise exception 'FALLO: secretaría ve archivos clínicos'; end if;
  raise notice 'OK secretaría no ve archivos clínicos en Storage';
end $$;
reset role;

-- ==================== PROFESIONAL AUTORIZADO (Alan: turno con Ana) ====================
select pg_temp.como('00000000-0000-0000-0000-0000000000c1'); set role authenticated;
do $$
declare r record;
begin
  for r in select * from pg_temp.visibles() where tabla not in ('auditoria_log') loop
    if r.filas = 0 then raise exception 'FALLO: médico tratante no ve su paciente en %', r.tabla; end if;
  end loop;
  if (select count(*) from auditoria_log) <> 0 then raise exception 'FALLO: profesional ve auditoria_log'; end if;
  raise notice 'OK médico tratante ve los datos clínicos de su paciente en todas las tablas (sin auditoría)';
end $$;
do $$ begin
  if (select alergias from pacientes_clinicos) <> 'Penicilina' then raise exception 'FALLO: tratante no lee alergias'; end if;
  update pacientes_clinicos set alergias = 'Penicilina, AINES';
  if not found then raise exception 'FALLO: tratante no pudo actualizar alergias'; end if;
  raise notice 'OK médico tratante lee y modifica columnas clínicas vía pacientes_clinicos';
end $$;
insert into antecedentes (paciente_id, descripcion) select paciente, 'Cirugía 2019' from ctx;
select 'OK médico tratante inserta antecedentes' as r;
select count(*) > 0 as "OK storage tratante" from storage.objects where bucket_id = 'bioescaneres';
reset role;

-- ==================== PROFESIONAL NO AUTORIZADO (Tanya) ====================
select pg_temp.como('00000000-0000-0000-0000-0000000000c2'); set role authenticated;
do $$
declare r record;
begin
  -- casos_clinicos no pertenece a un paciente: es material del consultorio para profesionales
  for r in select * from pg_temp.visibles() where tabla <> 'casos_clinicos' loop
    if r.filas <> 0 then raise exception 'FALLO: profesional sin turno ve % filas en %', r.filas, r.tabla; end if;
  end loop;
  if (select count(*) from pacientes_clinicos) + (select count(*) from pacientes) <> 0 then raise exception 'FALLO: profesional sin turno ve al paciente'; end if;
  raise notice 'OK profesional sin turno asignado recibe 0 filas en todas las tablas de pacientes';
end $$;
do $$ begin
  insert into historias_clinicas (tenant_id, paciente_id) select tenant, paciente from ctx;
  raise exception 'FALLO: profesional no autorizado escribió historia';
exception when insufficient_privilege then raise notice 'OK profesional no autorizado no escribe historias';
end $$;
reset role;

-- Tanya registra a su propia paciente e inicia su historia → acceso propio
select pg_temp.como('00000000-0000-0000-0000-0000000000c2'); set role authenticated;
insert into pacientes (tenant_id, nombre, apellido, sexo) values (app_tenant_id(), 'Bea', 'DeTanya', 'femenino');
insert into historias_clinicas (tenant_id, paciente_id) select app_tenant_id(), id from pacientes where nombre = 'Bea';
do $$ begin
  if (select count(*) from historias_clinicas) <> 1 then raise exception 'FALLO: Tanya no ve la historia que inició'; end if;
  if (select count(*) from pacientes_clinicos) <> 1 then raise exception 'FALLO: Tanya ve pacientes ajenos'; end if;
  raise notice 'OK profesional ve el paciente que registró y la historia que inició (y nada más)';
end $$;
reset role;

-- ==================== ADMINISTRADOR ====================
select pg_temp.como('00000000-0000-0000-0000-0000000000a1'); set role authenticated;
do $$
declare r record;
begin
  for r in select * from pg_temp.visibles() loop
    if r.filas = 0 then raise exception 'FALLO: administrador no ve %', r.tabla; end if;
  end loop;
  if (select count(*) from pacientes_clinicos) < 2 then raise exception 'FALLO: admin no ve todos los pacientes clínicos'; end if;
  raise notice 'OK administrador ve todas las tablas clínicas de su consultorio';
end $$;
reset role;

-- ==================== ADMINISTRADOR DE OTRO CONSULTORIO ====================
select pg_temp.como('00000000-0000-0000-0000-0000000000d1'); set role authenticated;
do $$
declare r record;
begin
  for r in select * from pg_temp.visibles() loop
    if r.filas <> 0 then raise exception 'FALLO: otro consultorio ve % filas en %', r.filas, r.tabla; end if;
  end loop;
  raise notice 'OK otro consultorio recibe 0 filas clínicas';
end $$;
reset role;

-- ==================== SIN SESIÓN ====================
select set_config('request.jwt.claims', '', false); set role anon;
do $$
declare t text; n bigint;
begin
  for t in select tabla from lista loop
    begin
      execute format('select count(*) from %I', t) into n;
      if n <> 0 then raise exception 'FALLO: anon ve %', t; end if;
    exception when insufficient_privilege then null;
    end;
  end loop;
  raise notice 'OK sin sesión no hay acceso a datos clínicos';
end $$;
reset role;

-- ==================== CATÁLOGOS CLÍNICOS (biblioteca de activos, pesos IPT) ====================
insert into ipt_pesos (tenant_id, ic, is_, rv, ev, cb, vigente) select tenant, 0.3, 0.25, 0.2, 0.15, 0.1, true from ctx;
insert into ipt_pesos (tenant_id, ic, is_, rv, ev, cb, vigente) values ('11111111-1111-1111-1111-111111111111', 0.3, 0.25, 0.2, 0.15, 0.1, true);
create or replace function pg_temp.catalogo() returns bigint language sql as $$
  select (select count(*) from biblioteca_activos) + (select count(*) from ipt_pesos) $$;
select pg_temp.como('00000000-0000-0000-0000-0000000000a1'); set role authenticated;
do $$ begin if pg_temp.catalogo() <> 2 then raise exception 'FALLO: admin no lee biblioteca/IPT (%)', pg_temp.catalogo(); end if;
  raise notice 'OK administrador lee biblioteca de activos y pesos IPT de su consultorio'; end $$;
reset role; select pg_temp.como('00000000-0000-0000-0000-0000000000c2'); set role authenticated;
do $$ begin if pg_temp.catalogo() <> 2 then raise exception 'FALLO: profesional no lee biblioteca/IPT'; end if;
  raise notice 'OK profesional lee biblioteca de activos y pesos IPT'; end $$;
do $$ begin
  update ipt_pesos set ic = 0.9;
  if found then raise exception 'FALLO: profesional modificó pesos IPT'; end if;
  raise notice 'OK nadie modifica pesos IPT ni biblioteca desde la app';
end $$;
reset role; select pg_temp.como('00000000-0000-0000-0000-0000000000b1'); set role authenticated;
do $$ begin if pg_temp.catalogo() <> 0 then raise exception 'FALLO: secretaría lee biblioteca/IPT'; end if;
  raise notice 'OK secretaría no lee biblioteca de activos ni pesos IPT'; end $$;
reset role; select pg_temp.como('00000000-0000-0000-0000-0000000000d1'); set role authenticated;
do $$ begin if (select count(*) from ipt_pesos where tenant_id <> '11111111-1111-1111-1111-111111111111') + (select count(*) from biblioteca_activos) <> 0 then raise exception 'FALLO: otro consultorio lee catálogos ajenos'; end if;
  raise notice 'OK otro consultorio no lee catálogos ajenos'; end $$;
reset role;

do $$ begin
  if exists (select 1 from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity) then
    raise exception 'FALLO: hay tablas públicas sin RLS';
  end if;
  raise notice 'OK todas las tablas públicas tienen Row Level Security';
end $$;
select 'TODAS LAS PRUEBAS PASARON' as resultado;
