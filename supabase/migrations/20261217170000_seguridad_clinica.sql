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
