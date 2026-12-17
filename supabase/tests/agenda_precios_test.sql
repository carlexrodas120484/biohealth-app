-- Pruebas: precios históricos, señas, saldos, liquidación, caja, auditoría y roles.
-- Correr SOLO en una base de prueba vacía con todas las migraciones aplicadas:
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/agenda_precios_test.sql
-- Cada verificación imprime "OK …"; ante un error se detiene con "FALLO …".
\set ON_ERROR_STOP 1
set client_min_messages = notice;

insert into auth.users (id, email) values
 ('00000000-0000-0000-0000-0000000000a1','admin@t'),
 ('00000000-0000-0000-0000-0000000000b1','secre@t'),
 ('00000000-0000-0000-0000-0000000000c1','alan@t'),
 ('00000000-0000-0000-0000-0000000000c2','carlos@t');
insert into usuarios (tenant_id, auth_id, nombre, rol) select tenant_id, '00000000-0000-0000-0000-0000000000b1', 'Secretaría', 'recepcion' from usuarios limit 1;
insert into usuarios (tenant_id, auth_id, nombre, rol) select tenant_id, '00000000-0000-0000-0000-0000000000c1', 'Alan', 'medico_invitado' from usuarios limit 1;
insert into usuarios (tenant_id, auth_id, nombre, rol) select tenant_id, '00000000-0000-0000-0000-0000000000c2', 'Carlos prof', 'medico_invitado' from usuarios limit 1;
update profesionales set usuario_id = (select id from usuarios where nombre='Alan') where nombre = 'Dr. Alan Bernal';
update profesionales set usuario_id = (select id from usuarios where nombre='Carlos prof') where nombre = 'Dr. Carlos Rodas';

create or replace function pg_temp.como(uid text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, false); end $$;
create or replace function pg_temp.ok(cond boolean, msg text) returns void language plpgsql as $$
begin if not cond then raise exception 'FALLO: %', msg; end if; raise notice 'OK %', msg; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql as $$ select id from servicios where nombre = n limit 1 $$;
create or replace function pg_temp.prof(n text) returns uuid language sql as $$ select id from profesionales where nombre = n limit 1 $$;

select pg_temp.ok((select count(*) from servicios) = 12, 'precarga de 12 servicios');
select pg_temp.ok((select precio from servicios where nombre='Ecografía morfológica') = 250000, 'ecografía morfológica Gs. 250.000');
select pg_temp.ok(exists (select 1 from profesionales where nombre='Dra. Belén Caballero') and exists (select 1 from profesionales where nombre='Lic. Belén Rodas'), 'Dra. Belén Caballero distinta de Lic. Belén Rodas');
select pg_temp.ok((select porcentaje_biohealth from servicios where nombre='PAP') = 30, '% BioHealth = 100 - % profesional');

-- ===================== SECRETARÍA =====================
select pg_temp.como('00000000-0000-0000-0000-0000000000b1'); set role authenticated;
insert into pacientes (tenant_id, nombre, apellido, sexo, telefono) values
  (app_tenant_id(), 'Ana', 'Benítez', 'femenino', '0981111222'),
  (app_tenant_id(), 'Juan', 'Pérez', 'masculino', '0982333444'),
  (app_tenant_id(), 'Otro', 'Paciente', 'masculino', '0983000000');

-- (2) precio automático: turno con ortomolecular sin indicar precio
insert into turnos (profesional_id, paciente_id, servicio_id, inicio)
  values (pg_temp.prof('Dr. Carlos Rodas'), (select id from pacientes where nombre='Ana'), pg_temp.svc('Consulta ortomolecular'), '2026-12-21 08:00-03');
select pg_temp.ok((select precio = 250000 and precio_lista = 250000 and porcentaje_profesional = 70 from turnos where inicio = '2026-12-21 08:00-03'),
  'precio automático del servicio (Gs. 250.000) guardado en el turno');

-- (3) ajuste excepcional por administración/secretaría
insert into turnos (profesional_id, paciente_id, servicio_id, inicio, precio)
  values (pg_temp.prof('Dr. Carlos Rodas'), (select id from pacientes where nombre='Juan'), pg_temp.svc('Consulta ortomolecular'), '2026-12-21 08:30-03', 200000);
select pg_temp.ok((select precio = 200000 and precio_lista = 250000 from turnos where inicio = '2026-12-21 08:30-03'),
  'precio excepcional (Gs. 200.000) guardado, con precio de lista 250.000 como referencia');

-- (8) ecografía de 60 min bloquea dos horarios; no se superpone
update servicios set duracion_min = 60 where false; -- (secretaría no edita servicios)
reset role; update servicios set duracion_min = 60 where nombre = 'Ecografía obstétrica'; set role authenticated;
insert into turnos (profesional_id, paciente_id, servicio_id, inicio)
  values (pg_temp.prof('Dr. Alan Bernal'), (select id from pacientes where nombre='Ana'), pg_temp.svc('Ecografía obstétrica'), '2026-12-23 08:00-03');
select pg_temp.ok((select fin - inicio = interval '60 minutes' from turnos where inicio = '2026-12-23 08:00-03'), 'servicio de 60 min ocupa 08:00–09:00');
do $$ begin
  insert into turnos (profesional_id, paciente_id, inicio)
    values (pg_temp.prof('Dr. Alan Bernal'), (select id from pacientes where nombre='Juan'), '2026-12-23 08:30-03');
  raise exception 'FALLO: permitió turno superpuesto a las 08:30';
exception when exclusion_violation then raise notice 'OK turno superpuesto del profesional bloqueado (08:30 dentro de la ecografía)';
end $$;
do $$ begin
  insert into turnos (profesional_id, paciente_id, inicio)
    values (pg_temp.prof('Lic. Belén Rodas'), (select id from pacientes where nombre='Ana'), '2026-12-23 08:15-03');
  raise exception 'FALLO: permitió al paciente dos turnos superpuestos';
exception when exclusion_violation then raise notice 'OK turno superpuesto del mismo paciente bloqueado';
end $$;

-- (5) seña parcial y (6) saldo
insert into pagos (turno_id, monto, metodo, tipo, paciente_id, profesional_id)
  select id, 50000, 'transferencia', 'sena', paciente_id, profesional_id from turnos where inicio = '2026-12-21 08:30-03';
select pg_temp.ok((select precio - (select sum(monto) from pagos p where p.turno_id = t.id and not anulado) from turnos t where inicio = '2026-12-21 08:30-03') = 150000,
  'seña de Gs. 50.000 → saldo Gs. 150.000 sobre el precio final');
do $$ begin
  insert into pagos (turno_id, monto, metodo, paciente_id, profesional_id)
    select id, 200000, 'efectivo', paciente_id, profesional_id from turnos where inicio = '2026-12-21 08:30-03';
  raise exception 'FALLO: aceptó cobrar más que el saldo (seña duplicada)';
exception when check_violation then raise notice 'OK no se puede cobrar de más: la seña no se duplica (%)', sqlerrm;
end $$;
insert into pagos (turno_id, monto, metodo, paciente_id, profesional_id)
  select id, 150000, 'efectivo', paciente_id, profesional_id from turnos where inicio = '2026-12-21 08:30-03';
update turnos set estado = 'atendido' where inicio = '2026-12-21 08:30-03';
update turnos set estado = 'en_espera' where inicio = '2026-12-21 08:00-03';
select pg_temp.ok((select estado::text from turnos where inicio = '2026-12-21 08:00-03') = 'en_espera', 'estado "en sala de espera"');

-- cierre de caja
select pg_temp.ok((fn_caja_abierta() ->> 'total')::bigint = 200000, 'caja abierta suma Gs. 200.000 (seña + saldo)');
select fn_cerrar_caja(150000, 'cierre de prueba');
select pg_temp.ok((select total = 200000 and efectivo_sistema = 150000 and diferencia = 0 and (por_metodo->>'transferencia')::bigint = 50000 from cierres_caja),
  'cierre de caja con totales por método');
do $$ begin
  update pagos set anulado = true, anulado_motivo = 'x' where tipo = 'sena';
  raise exception 'FALLO: secretaría anuló un cobro de caja cerrada';
exception when raise_exception then
  if sqlerrm like 'FALLO%' then raise; end if; raise notice 'OK cobro de caja cerrada sólo lo anula el administrador';
end $$;

-- (9) roles: secretaría sin liquidaciones, sin auditoría, sin datos clínicos
select pg_temp.ok((select count(*) from fn_liquidacion_preview('2026-12-01', '2026-12-31')) = 0, 'secretaría no ve liquidaciones');
select pg_temp.ok((select count(*) from auditoria) = 0, 'secretaría no ve la auditoría');
do $$ begin
  update servicios set precio = 1;
  if found then raise exception 'FALLO: secretaría cambió precios'; end if;
  raise notice 'OK secretaría no cambia precios de servicios';
end $$;
reset role;
insert into historias_clinicas (tenant_id, paciente_id) select tenant_id, id from pacientes where nombre in ('Juan', 'Otro');
select pg_temp.como('00000000-0000-0000-0000-0000000000b1'); set role authenticated;
select pg_temp.ok((select count(*) from historias_clinicas) = 0, 'secretaría no accede a historias clínicas');
do $$ begin
  insert into historias_clinicas (tenant_id, paciente_id) select tenant_id, id from pacientes where nombre = 'Ana';
  raise exception 'FALLO: secretaría escribió una historia clínica';
exception when insufficient_privilege then raise notice 'OK secretaría no escribe datos clínicos';
end $$;
reset role;

-- ===================== ADMINISTRADOR =====================
select pg_temp.como('00000000-0000-0000-0000-0000000000a1'); set role authenticated;
-- (1) cambio de precio del servicio, auditado
update servicios set precio = 300000, porcentaje_profesional = 60 where nombre = 'Consulta ortomolecular';
select pg_temp.ok(exists (select 1 from auditoria where tabla = 'servicios' and accion = 'cambio'
    and cambios -> 'precio' = '{"antes": 250000, "despues": 300000}'::jsonb and usuario_nombre is not null),
  'cambio de precio auditado (antes 250.000 → después 300.000, con usuario y fecha)');
-- (4) los turnos anteriores conservan su precio y su %
select pg_temp.ok((select precio = 250000 and porcentaje_profesional = 70 from turnos where inicio = '2026-12-21 08:00-03'),
  'turno anterior conserva precio histórico Gs. 250.000 y 70 %');
insert into turnos (profesional_id, paciente_id, servicio_id, inicio)
  values (pg_temp.prof('Dr. Carlos Rodas'), (select id from pacientes where nombre='Otro'), pg_temp.svc('Consulta ortomolecular'), '2026-12-22 09:00-03');
select pg_temp.ok((select precio = 300000 and porcentaje_profesional = 60 from turnos where inicio = '2026-12-22 09:00-03'),
  'turno nuevo toma el precio nuevo (Gs. 300.000, 60 %)');
-- (7) liquidación según precio final del turno (200.000 × 70 %)
select pg_temp.ok((select total_cobrado = 200000 and monto_profesional = 140000 and monto_clinica = 60000
    from fn_liquidacion_preview('2026-12-01', '2026-12-31') where nombre = 'Dr. Carlos Rodas'),
  'liquidación sobre el precio final: Gs. 200.000 → profesional 140.000 / BioHealth 60.000');
select fn_cerrar_liquidacion(pg_temp.prof('Dr. Carlos Rodas'), '2026-12-01', '2026-12-31');
do $$ begin
  update turnos set precio = 180000 where inicio = '2026-12-21 08:30-03';
  raise exception 'FALLO: cambió el precio de un turno liquidado';
exception when raise_exception then
  if sqlerrm like 'FALLO%' then raise; end if; raise notice 'OK turno liquidado no cambia de precio';
end $$;
-- borrado de servicio con turnos
do $$ begin
  delete from servicios where nombre = 'Consulta ortomolecular';
  raise exception 'FALLO: borró un servicio con turnos';
exception when foreign_key_violation then raise notice 'OK servicio con turnos no se borra (se desactiva)';
end $$;
update servicios set activo = false where nombre = 'Consulta ortomolecular';
delete from servicios where nombre = 'Ecografía renal';
select pg_temp.ok(not exists (select 1 from servicios where nombre = 'Ecografía renal'), 'servicio sin turnos sí se puede borrar');
select pg_temp.ok((select count(*) from auditoria where tabla in ('turnos','pagos','liquidaciones','cierres_caja')) >= 6, 'auditoría de turnos, cobros, caja y liquidaciones');
select pg_temp.ok((select count(*) from historias_clinicas) = 2, 'administrador ve historias clínicas');
reset role;

-- ===================== PROFESIONAL (Alan) =====================
select pg_temp.como('00000000-0000-0000-0000-0000000000c1'); set role authenticated;
select pg_temp.ok((select count(*) from pacientes) = 1 and (select nombre from pacientes) = 'Ana', 'profesional sólo ve pacientes asignados');
select pg_temp.ok((select count(*) from turnos) = 1, 'profesional sólo ve sus turnos');
select pg_temp.ok((select count(*) from historias_clinicas) = 0, 'profesional no ve historias de pacientes ajenos');
select pg_temp.ok((select count(*) from pagos) = 0 and (select count(*) from liquidaciones) = 0, 'profesional no ve cobros ni liquidaciones de otros');
insert into pacientes (tenant_id, nombre, apellido, sexo, telefono) values (app_tenant_id(), 'Nueva', 'DeAlan', 'femenino', '0984000000');
insert into turnos (profesional_id, paciente_id, servicio_id, inicio, precio)
  values (app_profesional_id(), (select id from pacientes where nombre='Nueva'), pg_temp.svc('Ecografía morfológica'), '2026-12-23 10:00-03', 1);
select pg_temp.ok((select precio from turnos where inicio = '2026-12-23 10:00-03') = 250000, 'profesional no puede fijar otro precio (se usa el de lista)');
do $$ begin
  update turnos set precio = 1000 where inicio = '2026-12-23 10:00-03';
  raise exception 'FALLO: profesional ajustó el precio';
exception when insufficient_privilege then raise notice 'OK profesional no ajusta precios';
end $$;
do $$ begin
  insert into pagos (paciente_id, profesional_id, monto, metodo) select paciente_id, profesional_id, 1000, 'efectivo' from turnos limit 1;
  raise exception 'FALLO: profesional registró cobro';
exception when insufficient_privilege then raise notice 'OK profesional no registra cobros';
end $$;
reset role;
select 'TODAS LAS PRUEBAS PASARON' as resultado;
