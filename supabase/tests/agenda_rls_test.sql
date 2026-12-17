-- Pruebas de reglas de la agenda (RLS, superposición, liquidación).
-- Correr SOLO en una base local/de prueba vacía (ej. `supabase start`), nunca en producción:
--   psql "$DB_URL" -f supabase/tests/agenda_rls_test.sql
-- Cada bloque imprime NOTICE "OK ..." o falla con "FALLO ...".
\set ON_ERROR_STOP 1
-- usuarios de prueba
insert into auth.users (id, email) values
 ('00000000-0000-0000-0000-00000000000a','admin@bh.test'),
 ('00000000-0000-0000-0000-00000000000b','secre@bh.test'),
 ('00000000-0000-0000-0000-00000000000c','alan@bh.test'),
 ('00000000-0000-0000-0000-00000000000d','otro@otra.test');
-- el primero se volvió medico_titular por el bootstrap; el resto se vincula a mano
insert into usuarios (tenant_id, auth_id, nombre, rol)
 select tenant_id, '00000000-0000-0000-0000-00000000000b', 'Secretaría', 'recepcion' from usuarios limit 1;
insert into usuarios (tenant_id, auth_id, nombre, rol)
 select tenant_id, '00000000-0000-0000-0000-00000000000c', 'Alan', 'medico_invitado' from usuarios limit 1;
insert into tenants (id, nombre) values ('11111111-1111-1111-1111-111111111111','Otra clínica');
insert into usuarios (tenant_id, auth_id, nombre, rol) values ('11111111-1111-1111-1111-111111111111','00000000-0000-0000-0000-00000000000d','Ajeno','medico_titular');
update profesionales set usuario_id = (select id from usuarios where auth_id='00000000-0000-0000-0000-00000000000c')
 where nombre = 'Dr. Alan Bernal' and tenant_id = (select tenant_id from usuarios where auth_id='00000000-0000-0000-0000-00000000000a');

select 'profesionales por tenant', tenant_id, count(*) from profesionales group by 1,2;
select 'horarios', count(*) from profesional_horarios;

create or replace function pg_temp.como(uid text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, false); end $$;

-- ---------- SECRETARÍA ----------
select pg_temp.como('00000000-0000-0000-0000-00000000000b');
set role authenticated;
select 'rol secretaria', app_rol_agenda();
insert into pacientes (tenant_id, nombre, apellido, sexo, documento, telefono)
  values (app_tenant_id(), 'Ana', 'Benítez', 'femenino', '4123456', '0981 111-222') ;
insert into pacientes (tenant_id, nombre, apellido, sexo, telefono)
  values (app_tenant_id(), 'Juan', 'Pérez', 'masculino', '0982333444');
select 'busqueda telefono', nombre from pacientes where telefono_digitos like '%0981111222%';

insert into turnos (profesional_id, paciente_id, inicio)
  select p.id, pa.id, '2026-12-21 08:00-03' from profesionales p, pacientes pa where p.nombre='Dr. Carlos Rodas' and pa.nombre='Ana';
select 'turno creado', estado, fin - inicio dur, precio from turnos;

do $$ begin
  insert into turnos (profesional_id, paciente_id, inicio)
    select p.id, pa.id, '2026-12-21 08:15-03' from profesionales p, pacientes pa where p.nombre='Dr. Carlos Rodas' and pa.nombre='Juan';
  raise exception 'FALLO: permitió superposición del profesional';
exception when exclusion_violation then raise notice 'OK superposición profesional bloqueada';
end $$;
do $$ begin
  insert into turnos (profesional_id, paciente_id, inicio)
    select p.id, pa.id, '2026-12-21 08:00-03' from profesionales p, pacientes pa where p.nombre='Lic. Belén Rodas' and pa.nombre='Ana';
  raise exception 'FALLO: permitió paciente duplicado a la misma hora';
exception when exclusion_violation then raise notice 'OK paciente duplicado bloqueado';
end $$;
-- turno contiguo sí se permite
insert into turnos (profesional_id, paciente_id, inicio, estado)
  select p.id, pa.id, '2026-12-21 08:30-03', 'confirmado' from profesionales p, pacientes pa where p.nombre='Dr. Carlos Rodas' and pa.nombre='Juan';
-- turno para Alan
insert into turnos (profesional_id, paciente_id, inicio, estado)
  select p.id, pa.id, '2026-12-23 09:00-03', 'confirmado' from profesionales p, pacientes pa where p.nombre='Dr. Alan Bernal' and pa.nombre='Juan';
-- cancelar libera el horario
update turnos set estado='cancelado' where inicio='2026-12-21 08:30-03';
insert into turnos (profesional_id, paciente_id, inicio)
  select p.id, pa.id, '2026-12-21 08:30-03' from profesionales p, pacientes pa where p.nombre='Dr. Carlos Rodas' and pa.nombre='Juan';
select 'OK reagendado tras cancelar', count(*) from turnos where inicio='2026-12-21 08:30-03';

-- cobros: seña + saldo
insert into pagos (turno_id, monto, metodo, tipo, fecha, paciente_id, profesional_id)
  select t.id, 50000, 'transferencia', 'sena', '2026-12-21 08:05-03', t.paciente_id, t.profesional_id from turnos t where inicio='2026-12-21 08:00-03';
insert into pagos (turno_id, monto, metodo, fecha, paciente_id, profesional_id)
  select t.id, 100000, 'qr', '2026-12-21 08:40-03', t.paciente_id, t.profesional_id from turnos t where inicio='2026-12-21 08:00-03';
update turnos set estado='atendido' where inicio='2026-12-21 08:00-03';
select 'resumen 21/12', fn_resumen_dia('2026-12-21');
do $$ begin
  update config_agenda set recordatorio_auto = true;
  if found then raise exception 'FALLO: secretaría modificó configuración'; end if;
  raise notice 'OK secretaría no modifica configuración';
end $$;
do $$ begin
  perform fn_cerrar_liquidacion((select id from profesionales where nombre='Dr. Carlos Rodas'), '2026-12-01', '2026-12-31');
  raise exception 'FALLO: secretaría liquidó';
exception when raise_exception then
  if sqlerrm like 'FALLO%' then raise; end if; raise notice 'OK secretaría no liquida: %', sqlerrm;
end $$;
select 'secretaria ve usuarios', count(*) from usuarios;
reset role;

-- ---------- PROFESIONAL (Alan) ----------
select pg_temp.como('00000000-0000-0000-0000-00000000000c');
set role authenticated;
select 'rol profesional', app_rol_agenda(), (select nombre from profesionales where id = app_profesional_id());
select 'alan ve turnos', count(*) from turnos;
select 'alan ve pagos', count(*) from pagos;
do $$ begin
  insert into pagos (paciente_id, profesional_id, monto, metodo)
    select paciente_id, profesional_id, 1000, 'efectivo' from turnos limit 1;
  raise exception 'FALLO: profesional registró pago';
exception when insufficient_privilege then raise notice 'OK profesional no registra cobros';
end $$;
update turnos set estado='atendido';
select 'alan marcó atendido', estado from turnos;
reset role;

-- ---------- ADMIN ----------
select pg_temp.como('00000000-0000-0000-0000-00000000000a');
set role authenticated;
select 'rol admin', app_rol_agenda();
select 'admin ve usuarios', count(*) from usuarios;
select 'preview', nombre, total_cobrado, monto_profesional, monto_clinica from fn_liquidacion_preview('2026-12-01','2026-12-31') where total_cobrado > 0;
select 'liquidación', fn_cerrar_liquidacion((select id from profesionales where nombre='Dr. Carlos Rodas'), '2026-12-01', '2026-12-31') is not null;
select 'liq guardada', total_cobrado, monto_profesional, monto_clinica, cantidad_pagos from liquidaciones;
do $$ begin
  update pagos set anulado = true where liquidacion_id is not null;
  raise exception 'FALLO: anuló pago liquidado';
exception when raise_exception then
  if sqlerrm like 'FALLO%' then raise; end if; raise notice 'OK pago liquidado bloqueado: %', sqlerrm;
end $$;
update config_agenda set recordatorio_auto = true;
select 'admin cambió config', recordatorio_auto from config_agenda;
reset role;

-- ---------- OTRO CONSULTORIO ----------
select pg_temp.como('00000000-0000-0000-0000-00000000000d');
set role authenticated;
select 'ajeno ve turnos', count(*) from turnos where tenant_id <> '11111111-1111-1111-1111-111111111111';
select 'ajeno ve pacientes ajenos', count(*) from pacientes where tenant_id <> '11111111-1111-1111-1111-111111111111';
select 'ajeno tiene sus 10 profesionales', count(*) from profesionales;
reset role;
-- ---------- ANÓNIMO ----------
select set_config('request.jwt.claims', '', false);
set role anon;
do $$ begin
  if (select count(*) from turnos) + (select count(*) from pagos) > 0 then raise exception 'FALLO anon ve datos'; end if;
  begin
    perform count(*) from pacientes;
    raise exception 'FALLO anon consulta pacientes';
  exception when insufficient_privilege then null;
  end;
  raise notice 'OK anon sin datos';
end $$;
reset role;
