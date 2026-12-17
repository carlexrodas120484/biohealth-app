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
