#!/usr/bin/env python3
"""Genera BIOHEALTH_INSTALACION_FINAL.sql a partir de las migraciones de la agenda.

Uso:  python3 scripts/generar_instalacion_final.py
El archivo resultante es lo que se pega en Supabase → SQL Editor.
"""
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
MIGRACIONES = [
    ("20261217120000", "agenda_medica"),
    ("20261217150000", "agenda_servicios_precios"),
    ("20261217160000", "agenda_precios_historicos_auditoria_caja"),
    ("20261217170000", "seguridad_clinica"),
    ("20261217180000", "catalogos_clinicos_rls"),
]

ENCABEZADO = r"""-- =====================================================================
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
"""

VERIFICACION = r"""
-- =====================================================================
-- HISTORIAL DE MIGRACIONES DE SUPABASE (evita que el CLI las repita)
-- =====================================================================
do $hist$
declare v record;
begin
  if to_regclass('supabase_migrations.schema_migrations') is null then return; end if;
  for v in select * from (values __VERSIONES__) as x(version, nombre) loop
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
"""


def main():
    partes = [ENCABEZADO]
    for version, nombre in MIGRACIONES:
        ruta = RAIZ / "supabase" / "migrations" / f"{version}_{nombre}.sql"
        partes.append(
            f"\n-- #####################################################################\n"
            f"-- MIGRACIÓN {version}_{nombre}.sql\n"
            f"-- #####################################################################\n"
        )
        partes.append(ruta.read_text(encoding="utf-8"))
    versiones = ", ".join(f"('{v}', '{n}')" for v, n in MIGRACIONES)
    partes.append(VERIFICACION.replace("__VERSIONES__", versiones))
    salida = RAIZ / "BIOHEALTH_INSTALACION_FINAL.sql"
    salida.write_text("".join(partes), encoding="utf-8")
    print(f"{salida} ({salida.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
