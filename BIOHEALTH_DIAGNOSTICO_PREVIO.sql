-- =====================================================================
-- BIOHEALTH – Medicina Avanzada · DIAGNÓSTICO PREVIO A LA INSTALACIÓN
-- ---------------------------------------------------------------------
-- SÓLO LECTURA. Es una única consulta SELECT: no crea, modifica ni borra
-- datos, permisos, políticas ni estructuras, y no deja nada guardado.
-- No muestra datos de pacientes ni secretos: sólo nombres de objetos de la
-- base (tablas, columnas, funciones, políticas, buckets) y cantidades.
--
-- Uso: Supabase → SQL Editor → pegar todo → Run. Resultado: una tabla.
--   Estados: OK · ADVERTENCIA · ERROR · NO VERIFICABLE
--   Columna "impide_instalar" = SÍ → hay que corregirlo antes de ejecutar
--   BIOHEALTH_INSTALACION_FINAL.sql (el instalador se detendría o fallaría).
--   La primera fila resume el resultado.
--
-- Revisa la compatibilidad con las migraciones pendientes:
--   20261217120000 agenda_medica · 20261217150000 agenda_servicios_precios
--   20261217160000 agenda_precios_historicos_auditoria_caja
--   20261217170000 seguridad_clinica · 20261217180000 catalogos_clinicos_rls
-- =====================================================================
with
-- ---------- referencias a objetos de otros esquemas, sólo si hay permiso de uso ----------
ref as (
  select
    case when coalesce(has_schema_privilege(to_regnamespace('storage'), 'USAGE'), false) then to_regclass('storage.objects') end as st_objects,
    case when coalesce(has_schema_privilege(to_regnamespace('storage'), 'USAGE'), false) then to_regclass('storage.buckets') end as st_buckets,
    case when coalesce(has_schema_privilege(to_regnamespace('supabase_migrations'), 'USAGE'), false) then to_regclass('supabase_migrations.schema_migrations') end as hist,
    case when coalesce(has_schema_privilege(to_regnamespace('auth'), 'USAGE'), false) then to_regclass('auth.users') end as auth_users
),
-- ---------- inventario del esquema actual (sólo catálogos del sistema) ----------
tab as (
  select c.relname::text as t, c.relkind, c.relrowsecurity as rls, c.oid,
         pg_get_userbyid(c.relowner) as dueno
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f')
),
col as (  -- catálogo interno: visible aunque el usuario no tenga permisos sobre la tabla
  select k.relname::text as t, a.attname::text as c, format_type(a.atttypid, null) as tipo,
         case when a.attgenerated = 's' then 'ALWAYS' else 'NEVER' end as generada
  from pg_attribute a join pg_class k on k.oid = a.attrelid
  where k.relnamespace = 'public'::regnamespace and k.relkind in ('r', 'p', 'v', 'm', 'f') and a.attnum > 0 and not a.attisdropped
),
pol as (
  select tablename::text as t, policyname::text as p, permissive::text as permissive,
         coalesce(qual, '') || ' ' || coalesce(with_check, '') as expr
  from pg_policies where schemaname = 'public'
),
fun as (
  select p.oid, p.proname::text as f, p.prosecdef as definer, p.prokind,
         pg_get_function_identity_arguments(p.oid) as args, pg_get_function_result(p.oid) as res,
         coalesce(p.prosrc, '') as src
  from pg_proc p where p.pronamespace = 'public'::regnamespace
),
-- ---------- lo que el sistema actual y el instalador necesitan ----------
req(t, c) as (values
  ('tenants','id'), ('tenants','nombre'),
  ('usuarios','id'), ('usuarios','tenant_id'), ('usuarios','auth_id'), ('usuarios','nombre'), ('usuarios','rol'), ('usuarios','activo'),
  ('pacientes','id'), ('pacientes','tenant_id'), ('pacientes','nombre'), ('pacientes','apellido'), ('pacientes','edad'), ('pacientes','sexo'),
  ('pacientes','ci'), ('pacientes','documento'), ('pacientes','telefono'), ('pacientes','fecha_nacimiento'), ('pacientes','correo'),
  ('pacientes','direccion'), ('pacientes','ciudad'), ('pacientes','ocupacion'), ('pacientes','motivo_consulta'),
  ('pacientes','antecedentes_personales'), ('pacientes','antecedentes_familiares'), ('pacientes','medicamentos_actuales'),
  ('pacientes','alergias'), ('pacientes','observaciones'), ('pacientes','deleted_at'), ('pacientes','created_at'), ('pacientes','updated_at'),
  ('historias_clinicas','id'), ('historias_clinicas','tenant_id'), ('historias_clinicas','paciente_id'),
  ('consultas','id'), ('consultas','tenant_id'), ('consultas','paciente_id'), ('consultas','medico_id'),
  ('formulas','id'), ('formulas','consulta_id'),
  ('biblioteca_activos','id'), ('biblioteca_activos','tenant_id'),
  ('ipt_pesos','id'), ('ipt_pesos','tenant_id'),
  ('auditoria_log','tenant_id'), ('auditoria_log','usuario_id'), ('auditoria_log','tabla'), ('auditoria_log','registro_id'),
  ('auditoria_log','accion'), ('auditoria_log','valores_previos'), ('auditoria_log','valores_nuevos'),
  ('casos_clinicos','id'), ('casos_clinicos','tenant_id')
),
req_faltan as (select r.t, r.c from req r where not exists (select 1 from col x where x.t = r.t and x.c = r.c)),
-- columnas que el código clínico usa en los tres objetos consultados
cod(t, c) as (values
  ('controles_clinicos','id'), ('controles_clinicos','tenant_id'), ('controles_clinicos','paciente_id'), ('controles_clinicos','fase'),
  ('controles_clinicos','ciclo_num'), ('controles_clinicos','reduccion_ipt_pct'), ('controles_clinicos','mejoria_objetivos_pct'),
  ('controles_clinicos','adherencia_pct'), ('controles_clinicos','semanas_en_fase'), ('controles_clinicos','bandera_roja_nueva'),
  ('controles_clinicos','reformulaciones_previas'), ('controles_clinicos','decision'), ('controles_clinicos','created_at'),
  ('evaluaciones_seguridad_formulacion','id'), ('evaluaciones_seguridad_formulacion','tenant_id'),
  ('evaluaciones_seguridad_formulacion','consulta_id'), ('evaluaciones_seguridad_formulacion','principio_id'),
  ('evaluaciones_seguridad_formulacion','nivel'), ('evaluaciones_seguridad_formulacion','motivo'),
  ('evaluaciones_seguridad_formulacion','datos_disparadores'), ('evaluaciones_seguridad_formulacion','resuelto'),
  ('evaluaciones_seguridad_formulacion','estado_resolucion'), ('evaluaciones_seguridad_formulacion','resolucion_tipo'),
  ('evaluaciones_seguridad_formulacion','resolucion_detalle'), ('evaluaciones_seguridad_formulacion','justificacion_resolucion'),
  ('evaluaciones_seguridad_formulacion','resuelto_por'), ('evaluaciones_seguridad_formulacion','resolved_at'),
  ('evaluaciones_seguridad_formulacion','created_at')
),
cod_faltan as (select t, string_agg(c, ', ' order by c) as cols from cod x
               where not exists (select 1 from col y where y.t = x.t and y.c = x.c) group by t),
-- tablas que crea la agenda y una columna que las identifica
agenda(t, marca) as (values
  ('profesionales','precio_consulta'), ('profesional_horarios','dia_semana'), ('profesional_jornadas','hora_inicio'),
  ('servicios','duracion_min'), ('turnos','profesional_id'), ('pagos','metodo'), ('liquidaciones','monto_profesional'),
  ('config_agenda','intervalo_min'), ('recordatorios_log','canal'), ('cierres_caja','efectivo_sistema'), ('auditoria','cambios')
),
-- funciones que crea el instalador (create or replace falla si cambia el tipo de resultado)
mias(f, args, res) as (values
  ('app_tenant_id','','uuid'), ('app_rol_agenda','','text'), ('app_es_admin','','boolean'), ('app_es_staff','','boolean'),
  ('app_profesional_id','','uuid'), ('fn_usuario_id','','uuid'), ('app_puede_ver_paciente','p_paciente uuid','boolean'),
  ('app_puede_ver_clinico','p_paciente uuid','boolean'), ('app_puede_ver_consulta','p_consulta uuid','boolean'),
  ('app_puede_ver_formula','p_formula uuid','boolean'), ('app_puede_ver_clinico_txt','p text','boolean'),
  ('fn_set_updated_at','','trigger'), ('fn_tenant_por_defecto','','trigger'), ('fn_turno_completar','','trigger'),
  ('fn_pago_completar','','trigger'), ('fn_seed_agenda','p_tenant uuid','void'), ('fn_seed_servicios','p_tenant uuid','void'),
  ('fn_tenant_nuevo_seed','','trigger'), ('fn_resumen_dia','p_fecha date','json'),
  ('fn_liquidacion_preview','p_desde date, p_hasta date','TABLE(profesional_id uuid, nombre text, porcentaje numeric, cantidad_pagos bigint, total_cobrado bigint, monto_profesional bigint, monto_clinica bigint)'),
  ('fn_cerrar_liquidacion','p_profesional uuid, p_desde date, p_hasta date, p_notas text','uuid'),
  ('fn_caja_abierta','','json'), ('fn_cerrar_caja','p_efectivo_contado bigint, p_notas text','uuid'),
  ('fn_servicio_proteger_borrado','','trigger'), ('fn_auditar','','trigger'), ('fn_auditoria','','trigger')
),
-- políticas que el instalador crea o reemplaza (por nombre)
pol_inst(p) as (values
  ('clinico_por_rol'), ('clinico_acceso'), ('clinico_lectura'), ('clinico_alta'), ('formulas_titular_modifica'),
  ('pacientes_por_rol'), ('usuarios_admin_select'), ('usuarios_admin_update'), ('casos_clinicos_acceso'),
  ('auditoria_log_admin'), ('tenants_propio'), ('ipt_compuertas_lectura'), ('biblioteca_lectura'), ('ipt_pesos_lectura')
),
-- tablas clínicas que el instalador detectará (paciente_id / consulta_id / formula_id)
clin as (
  select distinct x.t from col x join tab y on y.t = x.t and y.relkind in ('r', 'p')
  where x.c in ('paciente_id', 'consulta_id', 'formula_id')
    and x.t not in ('pacientes', 'turnos', 'pagos', 'agenda_turnos', 'recordatorios_log')
),
-- tablas sin RLS a las que el instalador dará acceso explícito
con_regla(t) as (values ('casos_clinicos'), ('tenants'), ('ipt_compuertas'), ('auditoria_log'), ('_seguridad_clinica_tablas')),
pac_conocidas(c) as (values
  ('id'),('tenant_id'),('nombre'),('apellido'),('edad'),('sexo'),('ci'),('documento'),('telefono'),('fecha_nacimiento'),('correo'),
  ('direccion'),('ciudad'),('ocupacion'),('motivo_consulta'),('antecedentes_personales'),('antecedentes_familiares'),
  ('medicamentos_actuales'),('alergias'),('observaciones'),('deleted_at'),('created_at'),('updated_at'),('telefono_digitos'),('creado_por')
),
repo_versiones(v) as (values
  ('0001'),('0002'),('0003'),('0004'),('0005'),('0006'),('0007'),('0008'),('0009'),('0010'),('0011'),('0012'),('0013'),('0014'),
  ('0015'),('0016'),('0017'),('0018'),('0019'),('0020'),('0021'),('0022'),('0023'),('0024'),('0025'),('0026'),
  ('20260909005500'),('20260909012000')
),
pendientes(v) as (values ('20261217120000'),('20261217150000'),('20261217160000'),('20261217170000'),('20261217180000')),
hist_ok as (select (select hist from ref) is not null
                   and coalesce(has_schema_privilege(to_regnamespace('supabase_migrations'), 'USAGE') and has_table_privilege((select hist from ref), 'SELECT'), false) as ok),
buckets_clin(b) as (values ('bioescaneres'),('laboratorios'),('estudios'),('documentos-clinicos'),('archivos-clinicos'),('recetas')),
-- ---------- consultas sobre datos, sólo si la estructura existe (devuelven números) ----------
dyn(id, cond, consulta) as (values
  ('roles_desconocidos', exists (select 1 from col where t = 'usuarios' and c = 'rol') and coalesce(has_table_privilege(to_regclass('public.usuarios'), 'SELECT'), false),
   'select count(*) as v from public.usuarios where rol not in (''medico_titular'',''recepcion'',''medico_invitado'') or rol is null'),
  ('roles_lista', exists (select 1 from col where t = 'usuarios' and c = 'rol') and coalesce(has_table_privilege(to_regclass('public.usuarios'), 'SELECT'), false),
   'select string_agg(rol || '': '' || n, '', '' order by rol) as v from (select coalesce(rol, ''(vacío)'') rol, count(*) n from public.usuarios group by 1) x'),
  ('auth_dup', exists (select 1 from col where t = 'usuarios' and c = 'auth_id') and coalesce(has_table_privilege(to_regclass('public.usuarios'), 'SELECT'), false),
   'select count(*) as v from (select auth_id from public.usuarios group by auth_id having count(*) > 1) x'),
  ('usuarios_sin_consultorio', exists (select 1 from col where t = 'usuarios' and c = 'tenant_id') and to_regclass('public.tenants') is not null and coalesce(has_table_privilege(to_regclass('public.tenants'), 'SELECT'), false) and coalesce(has_table_privilege(to_regclass('public.usuarios'), 'SELECT'), false),
   'select count(*) as v from public.usuarios u where not exists (select 1 from public.tenants t where t.id = u.tenant_id)'),
  ('recepcion_activa', exists (select 1 from col where t = 'usuarios' and c = 'activo') and exists (select 1 from col where t = 'usuarios' and c = 'rol') and coalesce(has_table_privilege(to_regclass('public.usuarios'), 'SELECT'), false),
   'select count(*) as v from public.usuarios where rol = ''recepcion'' and activo'),
  ('consultorios', to_regclass('public.tenants') is not null and coalesce(has_table_privilege(to_regclass('public.tenants'), 'SELECT'), false), 'select count(*) as v from public.tenants'),
  ('consultorios_sin_usuarios', to_regclass('public.tenants') is not null and exists (select 1 from col where t = 'usuarios' and c = 'tenant_id') and coalesce(has_table_privilege(to_regclass('public.tenants'), 'SELECT'), false) and coalesce(has_table_privilege(to_regclass('public.usuarios'), 'SELECT'), false),
   'select count(*) as v from public.tenants t where not exists (select 1 from public.usuarios u where u.tenant_id = t.id)'),
  ('n_pacientes', to_regclass('public.pacientes') is not null and coalesce(has_table_privilege(to_regclass('public.pacientes'), 'SELECT'), false), 'select count(*) as v from public.pacientes'),
  ('n_historias', to_regclass('public.historias_clinicas') is not null and coalesce(has_table_privilege(to_regclass('public.historias_clinicas'), 'SELECT'), false), 'select count(*) as v from public.historias_clinicas'),
  ('n_consultas', to_regclass('public.consultas') is not null and coalesce(has_table_privilege(to_regclass('public.consultas'), 'SELECT'), false), 'select count(*) as v from public.consultas'),
  ('n_formulas', to_regclass('public.formulas') is not null and coalesce(has_table_privilege(to_regclass('public.formulas'), 'SELECT'), false), 'select count(*) as v from public.formulas'),
  ('n_fase_asig', to_regclass('public.fase_asignaciones') is not null and coalesce(has_table_privilege(to_regclass('public.fase_asignaciones'), 'SELECT'), false), 'select count(*) as v from public.fase_asignaciones'),
  ('n_controles', to_regclass('public.controles_clinicos') is not null and coalesce(has_table_privilege(to_regclass('public.controles_clinicos'), 'SELECT'), false), 'select count(*) as v from public.controles_clinicos'),
  ('n_evaluaciones', to_regclass('public.evaluaciones_seguridad_formulacion') is not null and coalesce(has_table_privilege(to_regclass('public.evaluaciones_seguridad_formulacion'), 'SELECT'), false), 'select count(*) as v from public.evaluaciones_seguridad_formulacion'),
  ('consultas_con_contexto', exists (select 1 from col where t = 'consultas' and c = 'contexto_seguridad') and coalesce(has_table_privilege(to_regclass('public.consultas'), 'SELECT'), false),
   'select count(*) as v from public.consultas where contexto_seguridad is not null'),
  ('auditlog_sin_consultorio', exists (select 1 from col where t = 'auditoria_log' and c = 'tenant_id') and coalesce(has_table_privilege(to_regclass('public.auditoria_log'), 'SELECT'), false),
   'select count(*) as v from public.auditoria_log where tenant_id is null'),
  ('telefono_digitos_generada', exists (select 1 from col where t = 'pacientes' and c = 'telefono_digitos'),
   'select count(*) as v from pg_attribute where attrelid = ''public.pacientes''::regclass and attname = ''telefono_digitos'' and attgenerated = ''s'''),
  ('prof_dup', exists (select 1 from col where t = 'profesionales' and c = 'precio_consulta') and coalesce(has_table_privilege(to_regclass('public.profesionales'), 'SELECT'), false),
   'select count(*) as v from (select 1 from public.profesionales group by tenant_id, nombre having count(*) > 1) x'),
  ('n_prof', exists (select 1 from col where t = 'profesionales' and c = 'precio_consulta') and coalesce(has_table_privilege(to_regclass('public.profesionales'), 'SELECT'), false), 'select count(*) as v from public.profesionales'),
  ('serv_dup', exists (select 1 from col where t = 'servicios' and c = 'duracion_min') and coalesce(has_table_privilege(to_regclass('public.servicios'), 'SELECT'), false),
   'select count(*) as v from (select 1 from public.servicios group by tenant_id, profesional_id, lower(nombre) having count(*) > 1) x'),
  ('n_serv', exists (select 1 from col where t = 'servicios' and c = 'duracion_min') and coalesce(has_table_privilege(to_regclass('public.servicios'), 'SELECT'), false), 'select count(*) as v from public.servicios'),
  ('turnos_superpuestos', exists (select 1 from col where t = 'turnos' and c = 'profesional_id') and exists (select 1 from col where t = 'turnos' and c = 'fin') and coalesce(has_table_privilege(to_regclass('public.turnos'), 'SELECT'), false),
   'select count(*) as v from public.turnos a join public.turnos b on a.id < b.id and a.profesional_id = b.profesional_id and a.estado::text <> ''cancelado'' and b.estado::text <> ''cancelado'' and a.inicio < b.fin and b.inicio < a.fin'),
  ('n_turnos', exists (select 1 from col where t = 'turnos' and c = 'profesional_id') and coalesce(has_table_privilege(to_regclass('public.turnos'), 'SELECT'), false), 'select count(*) as v from public.turnos'),
  ('cobros_excedidos', exists (select 1 from col where t = 'pagos' and c = 'metodo') and exists (select 1 from col where t = 'turnos' and c = 'precio') and coalesce(has_table_privilege(to_regclass('public.pagos'), 'SELECT'), false) and coalesce(has_table_privilege(to_regclass('public.turnos'), 'SELECT'), false),
   'select count(*) as v from (select t.id from public.turnos t join public.pagos p on p.turno_id = t.id and not p.anulado group by t.id, t.precio having sum(p.monto) > t.precio) x'),
  ('hist_total', (select ok from hist_ok), 'select count(*) as v from supabase_migrations.schema_migrations'),
  ('hist_ultima', (select ok from hist_ok), 'select max(version) as v from supabase_migrations.schema_migrations'),
  ('hist_repo_faltan', (select ok from hist_ok),
   'select string_agg(v, '', '' order by v) as v from (values (''0001''),(''0002''),(''0003''),(''0004''),(''0005''),(''0006''),(''0007''),(''0008''),(''0009''),(''0010''),(''0011''),(''0012''),(''0013''),(''0014''),(''0015''),(''0016''),(''0017''),(''0018''),(''0019''),(''0020''),(''0021''),(''0022''),(''0023''),(''0024''),(''0025''),(''0026''),(''20260909005500''),(''20260909012000'')) r(v) where not exists (select 1 from supabase_migrations.schema_migrations m where m.version = r.v)'),
  ('hist_pendientes_ya', (select ok from hist_ok),
   'select string_agg(version, '', '' order by version) as v from supabase_migrations.schema_migrations where version in (''20261217120000'',''20261217150000'',''20261217160000'',''20261217170000'',''20261217180000'')'),
  ('st_objetos', (select st_objects from ref) is not null and coalesce(has_schema_privilege(to_regnamespace('storage'), 'USAGE') and has_table_privilege((select st_objects from ref), 'SELECT'), false),
   'select string_agg(bucket_id || '': '' || n, '', '' order by bucket_id) as v from (select bucket_id, count(*) n from storage.objects group by bucket_id) x'),
  ('st_rutas_invalidas', (select st_objects from ref) is not null and coalesce(has_schema_privilege(to_regnamespace('storage'), 'USAGE') and has_table_privilege((select st_objects from ref), 'SELECT'), false),
   'select count(*) as v from storage.objects where bucket_id in (''bioescaneres'',''laboratorios'',''estudios'',''documentos-clinicos'',''archivos-clinicos'',''recetas'') and coalesce((storage.foldername(name))[2], '''') !~* ''^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'''),
  ('st_buckets_publicos', (select st_buckets from ref) is not null and coalesce(has_schema_privilege(to_regnamespace('storage'), 'USAGE') and has_table_privilege((select st_buckets from ref), 'SELECT'), false),
   'select string_agg(id, '', '' order by id) as v from storage.buckets where public'),
  ('st_buckets_clin_publicos', (select st_buckets from ref) is not null and coalesce(has_schema_privilege(to_regnamespace('storage'), 'USAGE') and has_table_privilege((select st_buckets from ref), 'SELECT'), false),
   'select string_agg(id, '', '' order by id) as v from storage.buckets where public and id in (''bioescaneres'',''laboratorios'',''estudios'',''documentos-clinicos'',''archivos-clinicos'',''recetas'')'),
  ('st_buckets_total', (select st_buckets from ref) is not null and coalesce(has_schema_privilege(to_regnamespace('storage'), 'USAGE') and has_table_privilege((select st_buckets from ref), 'SELECT'), false),
   'select count(*) as v from storage.buckets')
),
dynr as (
  select id, cond,
         case when cond then (xpath('//v/text()', query_to_xml(consulta, false, true, '')))[1]::text end as v
  from dyn
),
d as (select id, cond, v from dynr),
-- ---------- verificaciones ----------
chk(orden, area, verificacion, estado, detalle, impide) as (

  -- ===== 1. Objetos usados por el código clínico =====
  select 101, '1. Objetos clínicos', 'Tabla controles_clinicos (módulo Control)',
    case when to_regclass('public.controles_clinicos') is null then 'ADVERTENCIA'
         when exists (select 1 from cod_faltan where t = 'controles_clinicos') then 'ADVERTENCIA' else 'OK' end,
    case when to_regclass('public.controles_clinicos') is null
           then 'No existe. El módulo Control y el panel clínico fallarán (error 500). El instalador no la crea.'
         when exists (select 1 from cod_faltan where t = 'controles_clinicos')
           then 'Existe pero le faltan columnas que usa el código: ' || (select cols from cod_faltan where t = 'controles_clinicos')
         else 'Existe con las columnas que usa el código (' || (select v from d where id = 'n_controles') || ' registros).' end,
    'NO'
  union all
  select 102, '1. Objetos clínicos', 'controles_clinicos: protección actual',
    case when to_regclass('public.controles_clinicos') is null then 'NO VERIFICABLE'
         when not exists (select 1 from col where t = 'controles_clinicos' and c in ('paciente_id', 'consulta_id')) then 'ADVERTENCIA'
         when not (select rls from tab where t = 'controles_clinicos') then 'ADVERTENCIA' else 'OK' end,
    case when to_regclass('public.controles_clinicos') is null then 'La tabla no existe.'
         else 'RLS ' || case when (select rls from tab where t = 'controles_clinicos') then 'activa' else 'INACTIVA (cualquier usuario podría leerla hoy)' end
              || '; políticas: ' || coalesce((select string_agg(p, ', ') from pol where t = 'controles_clinicos'), 'ninguna')
              || case when exists (select 1 from col where t = 'controles_clinicos' and c = 'paciente_id')
                      then '. El instalador la protegerá con la regla clínica (tiene paciente_id).'
                      else '. SIN paciente_id/consulta_id: el instalador no podrá aplicarle la regla clínica.' end end,
    'NO'
  union all
  select 103, '1. Objetos clínicos', 'Columna consultas.contexto_seguridad (seguridad de formulación)',
    case when not exists (select 1 from col where t = 'consultas' and c = 'contexto_seguridad') then 'ADVERTENCIA'
         when (select tipo from col where t = 'consultas' and c = 'contexto_seguridad') not in ('jsonb', 'json') then 'ADVERTENCIA' else 'OK' end,
    case when not exists (select 1 from col where t = 'consultas' and c = 'contexto_seguridad')
           then 'No existe. La pantalla de seguridad de formulación fallará (error 500). El instalador no la crea.'
         else 'Existe, tipo ' || (select tipo from col where t = 'consultas' and c = 'contexto_seguridad')
              || ' (el código espera json/jsonb); ' || (select v from d where id = 'consultas_con_contexto') || ' consultas con datos.' end,
    'NO'
  union all
  select 104, '1. Objetos clínicos', 'Tabla evaluaciones_seguridad_formulacion',
    case when to_regclass('public.evaluaciones_seguridad_formulacion') is null then 'ADVERTENCIA'
         when exists (select 1 from cod_faltan where t = 'evaluaciones_seguridad_formulacion') then 'ADVERTENCIA' else 'OK' end,
    case when to_regclass('public.evaluaciones_seguridad_formulacion') is null
           then 'No existe. Las alertas de formulación no se podrán resolver. Ninguna migración del repositorio la crea.'
         when exists (select 1 from cod_faltan where t = 'evaluaciones_seguridad_formulacion')
           then 'Existe pero faltan columnas (¿no se aplicó 20260909012000?): ' || (select cols from cod_faltan where t = 'evaluaciones_seguridad_formulacion')
         else 'Existe con las columnas que usa el código (' || (select v from d where id = 'n_evaluaciones') || ' registros). Tiene consulta_id: quedará cubierta por la regla clínica.' end,
    'NO'
  union all
  select 105, '1. Objetos clínicos', 'Funciones de seguridad de formulación',
    case when not exists (select 1 from fun where f = 'evaluar_seguridad_contextual') or not exists (select 1 from fun where f = 'alertas_seguridad_contextual')
           then 'ADVERTENCIA' else 'OK' end,
    'evaluar_seguridad_contextual: ' || case when exists (select 1 from fun where f = 'evaluar_seguridad_contextual') then 'existe' else 'NO existe' end
    || '; alertas_seguridad_contextual: ' || coalesce((select case when definer then 'existe (security definer, el instalador le agregará control de acceso)' else 'existe (invoker)' end from fun where f = 'alertas_seguridad_contextual' limit 1), 'NO existe')
    || '; resolver_alerta_seguridad_formulacion: ' || coalesce((select case when definer then 'existe (security definer, el instalador le agregará control de acceso)' else 'existe (invoker)' end from fun where f = 'resolver_alerta_seguridad_formulacion' limit 1), 'NO existe'),
    'NO'

  -- ===== 2. Compatibilidad con las cinco migraciones =====
  union all
  select 201, '2. Compatibilidad', 'Versión de PostgreSQL',
    case when current_setting('server_version_num')::int >= 140000 then 'OK' else 'ERROR' end,
    'PostgreSQL ' || current_setting('server_version') || ' (se requiere 14 o superior).',
    case when current_setting('server_version_num')::int >= 140000 then 'NO' else 'SÍ' end
  union all
  select 202, '2. Compatibilidad', 'Esquemas y funciones de Supabase (auth, storage, extensions)',
    case when to_regnamespace('auth') is null or not exists (select 1 from pg_proc where proname = 'uid' and pronamespace = to_regnamespace('auth'))
           then 'ERROR' else 'OK' end,
    'auth: ' || case when to_regnamespace('auth') is not null then 'sí' else 'NO' end
    || '; auth.uid(): ' || case when exists (select 1 from pg_proc where proname = 'uid' and pronamespace = to_regnamespace('auth')) then 'sí' else 'NO' end
    || '; auth.users: ' || case when (select auth_users from ref) is not null then 'sí' when to_regnamespace('auth') is not null and not coalesce(has_schema_privilege(to_regnamespace('auth'), 'USAGE'), false) then 'sin permiso para verificar' else 'NO' end
    || '; storage: ' || case when to_regnamespace('storage') is not null then 'sí' else 'no' end
    || '; extensions: ' || case when to_regnamespace('extensions') is not null then 'sí' else 'no' end,
    case when to_regnamespace('auth') is null or not exists (select 1 from pg_proc where proname = 'uid' and pronamespace = to_regnamespace('auth')) then 'SÍ' else 'NO' end
  union all
  select 203, '2. Compatibilidad', 'Extensión btree_gist (turnos sin superposición)',
    case when exists (select 1 from pg_extension where extname = 'btree_gist') then 'OK'
         when exists (select 1 from pg_available_extensions where name = 'btree_gist') then 'OK' else 'ERROR' end,
    case when exists (select 1 from pg_extension where extname = 'btree_gist')
           then 'Instalada en el esquema ' || (select n.nspname from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'btree_gist') || '.'
         when exists (select 1 from pg_available_extensions where name = 'btree_gist') then 'Disponible; el instalador la activará.'
         else 'No disponible en este servidor.' end,
    case when exists (select 1 from pg_available_extensions where name = 'btree_gist') then 'NO' else 'SÍ' end
  union all
  select 204, '2. Compatibilidad', 'Roles de base de datos de Supabase',
    case when (select count(*) from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) = 3 then 'OK' else 'ERROR' end,
    'anon, authenticated, service_role: ' || (select count(*) from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) || ' de 3 presentes. Usuario actual: ' || current_user || '.',
    case when (select count(*) from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) = 3 then 'NO' else 'SÍ' end
  union all
  select 205, '2. Compatibilidad', 'Tablas y columnas que el instalador necesita',
    case when exists (select 1 from req_faltan) then 'ERROR' else 'OK' end,
    coalesce('Faltan: ' || (select string_agg(t || '.' || c, ', ' order by t, c) from req_faltan), 'Todas presentes (' || (select count(*) from req) || ' columnas en 11 tablas).'),
    case when exists (select 1 from req_faltan) then 'SÍ' else 'NO' end
  union all
  select 206, '2. Compatibilidad', 'Roles de la aplicación en usuarios',
    case when not (select cond from d where id = 'roles_desconocidos') then 'NO VERIFICABLE'
         when (select v from d where id = 'roles_desconocidos')::int > 0 then 'ERROR' else 'OK' end,
    case when not (select cond from d where id = 'roles_desconocidos') then 'No existe usuarios.rol.'
         else 'Cantidad por rol: ' || coalesce((select v from d where id = 'roles_lista'), 'sin usuarios')
              || case when (select v from d where id = 'roles_desconocidos')::int > 0 then '. Hay roles distintos de medico_titular / recepcion / medico_invitado.' else '.' end end,
    case when coalesce((select v from d where id = 'roles_desconocidos')::int, 0) > 0 then 'SÍ' else 'NO' end
  union all
  select 207, '2. Compatibilidad', 'Usuarios duplicados o sin consultorio',
    case when not (select cond from d where id = 'auth_dup') then 'NO VERIFICABLE'
         when (select v from d where id = 'auth_dup')::int > 0 then 'ERROR'
         when coalesce((select v from d where id = 'usuarios_sin_consultorio')::int, 0) > 0 then 'ADVERTENCIA' else 'OK' end,
    'Cuentas repetidas (auth_id): ' || coalesce((select v from d where id = 'auth_dup'), '?')
    || '; usuarios sin consultorio válido: ' || coalesce((select v from d where id = 'usuarios_sin_consultorio'), '?')
    || '; consultorios: ' || coalesce((select v from d where id = 'consultorios'), '?')
    || ' (sin usuarios: ' || coalesce((select v from d where id = 'consultorios_sin_usuarios'), '?') || ').',
    case when coalesce((select v from d where id = 'auth_dup')::int, 0) > 0 then 'SÍ' else 'NO' end
  union all
  select 208, '2. Compatibilidad', 'Tablas de la agenda ya existentes',
    case when exists (select 1 from agenda a join tab y on y.t = a.t where not exists (select 1 from col where t = a.t and c = a.marca)) then 'ERROR'
         when (select count(*) from agenda a where exists (select 1 from tab where t = a.t)) between 1 and 10 then 'ADVERTENCIA'
         else 'OK' end,
    case when exists (select 1 from agenda a join tab y on y.t = a.t where not exists (select 1 from col where t = a.t and c = a.marca))
           then 'Existen con OTRA estructura (conflicto de nombre): ' || (select string_agg(a.t, ', ') from agenda a join tab y on y.t = a.t where not exists (select 1 from col where t = a.t and c = a.marca))
         when not exists (select 1 from agenda a join tab y on y.t = a.t) then 'Ninguna existe: instalación nueva.'
         when (select count(*) from agenda a where exists (select 1 from tab where t = a.t)) = 11 then 'Las 11 ya existen (la agenda ya se instaló antes; reejecutar es seguro).'
         else 'Instalación parcial: existen ' || (select string_agg(a.t, ', ') from agenda a join tab y on y.t = a.t) || '. El instalador completa lo que falta.' end,
    case when exists (select 1 from agenda a join tab y on y.t = a.t where not exists (select 1 from col where t = a.t and c = a.marca)) then 'SÍ' else 'NO' end
  union all
  select 209, '2. Compatibilidad', 'Nombres reservados: vista pacientes_clinicos y tipo estado_turno',
    case when exists (select 1 from tab where t = 'pacientes_clinicos' and relkind <> 'v') then 'ERROR'
         when to_regtype('public.estado_turno') is not null and exists (
              select 1 from unnest(array['por_confirmar','confirmado','atendido','cancelado','ausente']) e
              where not exists (select 1 from pg_enum where enumtypid = to_regtype('public.estado_turno') and enumlabel = e)) then 'ERROR'
         else 'OK' end,
    'pacientes_clinicos: ' || coalesce((select case relkind when 'v' then 'vista existente (se recrea)' else 'EXISTE Y NO ES UNA VISTA' end from tab where t = 'pacientes_clinicos'), 'no existe')
    || '; estado_turno: ' || case when to_regtype('public.estado_turno') is null then 'no existe'
         else (select string_agg(enumlabel, ', ' order by enumsortorder) from pg_enum where enumtypid = to_regtype('public.estado_turno')) end,
    case when exists (select 1 from tab where t = 'pacientes_clinicos' and relkind <> 'v')
           or (to_regtype('public.estado_turno') is not null and exists (
              select 1 from unnest(array['por_confirmar','confirmado','atendido','cancelado','ausente']) e
              where not exists (select 1 from pg_enum where enumtypid = to_regtype('public.estado_turno') and enumlabel = e))) then 'SÍ' else 'NO' end
  union all
  select 210, '2. Compatibilidad', 'Propiedad de las tablas (para crear políticas y columnas)',
    case when exists (select 1 from tab where relkind in ('r', 'p') and not pg_has_role(current_user, dueno, 'USAGE')) then 'ERROR' else 'OK' end,
    coalesce('Tablas de otro dueño que el usuario actual no controla: ' || (select string_agg(t || ' (' || dueno || ')', ', ') from tab where relkind in ('r', 'p') and not pg_has_role(current_user, dueno, 'USAGE')),
             'El usuario actual (' || current_user || ') puede modificar las ' || (select count(*) from tab where relkind in ('r', 'p')) || ' tablas públicas.'),
    case when exists (select 1 from tab where relkind in ('r', 'p') and not pg_has_role(current_user, dueno, 'USAGE')) then 'SÍ' else 'NO' end
  union all
  select 211, '2. Compatibilidad', 'Prueba final del instalador con cuenta de secretaría (verificación 9)',
    case when not exists (select 1 from pg_roles where rolname = 'authenticated') or not pg_has_role(current_user, 'authenticated', 'MEMBER') then 'ADVERTENCIA'
         when coalesce((select v from d where id = 'recepcion_activa')::int, 0) = 0 then 'ADVERTENCIA' else 'OK' end,
    case when not exists (select 1 from pg_roles where rolname = 'authenticated') or not pg_has_role(current_user, 'authenticated', 'MEMBER') then 'El usuario actual no puede actuar como "authenticated": la verificación 9 quedará OMITIDA.'
         when coalesce((select v from d where id = 'recepcion_activa')::int, 0) = 0 then 'No hay usuarios de secretaría activos: la verificación 9 quedará OMITIDA.'
         else 'Se podrá probar con una cuenta real de secretaría (' || (select v from d where id = 'recepcion_activa') || ' activas).' end,
    'NO'

  -- ===== 3. Funciones, políticas, permisos =====
  union all
  select 301, '3. Conflictos', 'Funciones con el mismo nombre y otro tipo de resultado',
    case when exists (select 1 from mias m join fun f on f.f = m.f and f.args = m.args where f.res <> m.res) then 'ERROR' else 'OK' end,
    coalesce('El instalador no podrá reemplazar: ' || (select string_agg(f.f || '(' || f.args || ') devuelve ' || f.res, '; ') from mias m join fun f on f.f = m.f and f.args = m.args where f.res <> m.res),
             'Sin conflictos (' || (select count(*) from mias m where exists (select 1 from fun f where f.f = m.f)) || ' de ' || (select count(*) from mias) || ' ya existen con la misma firma).'),
    case when exists (select 1 from mias m join fun f on f.f = m.f and f.args = m.args where f.res <> m.res) then 'SÍ' else 'NO' end
  union all
  select 302, '3. Conflictos', 'Funciones homónimas con otros argumentos',
    case when exists (select 1 from fun f where f.f in (select f from mias) and not exists (select 1 from mias m where m.f = f.f and m.args = f.args)) then 'ADVERTENCIA' else 'OK' end,
    coalesce('Quedarían dos versiones: ' || (select string_agg(f.f || '(' || f.args || ')', '; ') from fun f where f.f in (select f from mias) and not exists (select 1 from mias m where m.f = f.f and m.args = f.args)), 'Ninguna.'),
    'NO'
  union all
  select 303, '3. Conflictos', 'Políticas existentes que el instalador reemplazará (mismo nombre)',
    case when not exists (select 1 from pol where p in (select p from pol_inst)) then 'OK'
         when to_regclass('public._seguridad_clinica_tablas') is not null then 'OK' else 'ADVERTENCIA' end,
    case when not exists (select 1 from pol where p in (select p from pol_inst)) then 'Ninguna (instalación nueva).'
         when to_regclass('public._seguridad_clinica_tablas') is not null
           then (select count(*) from pol where p in (select p from pol_inst)) || ' políticas de una instalación anterior de este mismo instalador (se recrean iguales).'
         else 'Existen políticas ajenas con nombres que el instalador reemplazará: ' || (select string_agg(t || '.' || p, ', ' order by t, p) from pol where p in (select p from pol_inst)) end,
    'NO'
  union all
  select 304, '3. Conflictos', 'Políticas basadas en auth.jwt() (no funcionan con el token de Supabase)',
    case when exists (select 1 from pol where expr like '%auth.jwt()%') then 'ADVERTENCIA' else 'OK' end,
    coalesce((select string_agg(t || '.' || p, ', ' order by t, p) from pol where expr like '%auth.jwt()%')
             || '. Las de biblioteca_activos e ipt_pesos se reemplazan; en consultas y formulas se agrega una política que funciona; las demás quedan sin efecto.', 'Ninguna.'),
    'NO'
  union all
  select 305, '3. Conflictos', 'Tablas públicas sin RLS (el instalador la activará)',
    case when exists (select 1 from tab where relkind in ('r', 'p') and not rls and t not in (select t from clin) and t not in (select t from con_regla) and t not in (select t from agenda)) then 'ADVERTENCIA'
         when exists (select 1 from tab where relkind in ('r', 'p') and not rls) then 'ADVERTENCIA' else 'OK' end,
    coalesce('HOY sin RLS (cualquier usuario con sesión puede leerlas): ' || (select string_agg(t, ', ' order by t) from tab where relkind in ('r', 'p') and not rls) || '. El instalador las protege.', 'Todas tienen RLS.')
    || coalesce(' Quedarán CERRADAS para la app (sin reglas de acceso): ' || (select string_agg(t, ', ' order by t) from tab where relkind in ('r', 'p') and not rls and t not in (select t from clin) and t not in (select t from con_regla) and t not in (select t from agenda)) || '.', ''),
    'NO'
  union all
  select 306, '3. Conflictos', 'Tablas con RLS y sin ninguna política (hoy ya cerradas)',
    case when exists (select 1 from tab y where relkind in ('r', 'p') and rls and not exists (select 1 from pol where t = y.t)) then 'ADVERTENCIA' else 'OK' end,
    coalesce((select string_agg(t, ', ' order by t) from tab y where relkind in ('r', 'p') and rls and not exists (select 1 from pol where t = y.t))
             || '. Las que sean clínicas recibirán la regla clínica; el resto sigue cerrado.', 'Ninguna.'),
    'NO'
  union all
  select 307, '3. Conflictos', 'Columnas de pacientes no reconocidas (secretaría podría leerlas)',
    case when exists (select 1 from col x where t = 'pacientes' and not exists (select 1 from pac_conocidas k where k.c = x.c)
                      and x.c ~* '(diagn|alerg|medic|farmac|antecedent|patolog|tratam|clinic|sintom|histor|evoluc|recet|estudio|laborat|psiq|embaraz|cirug)') then 'ERROR'
         when exists (select 1 from col x where t = 'pacientes' and not exists (select 1 from pac_conocidas k where k.c = x.c)) then 'ADVERTENCIA' else 'OK' end,
    coalesce('Columnas extra: ' || (select string_agg(c, ', ') from col x where t = 'pacientes' and not exists (select 1 from pac_conocidas k where k.c = x.c))
             || '. Quedarían legibles para secretaría. Las de nombre clínico impiden instalar hasta decidir cómo protegerlas.', 'Ninguna: sólo las columnas conocidas.'),
    case when exists (select 1 from col x where t = 'pacientes' and not exists (select 1 from pac_conocidas k where k.c = x.c)
                      and x.c ~* '(diagn|alerg|medic|farmac|antecedent|patolog|tratam|clinic|sintom|histor|evoluc|recet|estudio|laborat|psiq|embaraz|cirug)') then 'SÍ' else 'NO' end
  union all
  select 308, '3. Conflictos', 'Columna pacientes.telefono_digitos',
    case when not exists (select 1 from col where t = 'pacientes' and c = 'telefono_digitos') then 'OK'
         when (select v from d where id = 'telefono_digitos_generada')::int = 1 then 'OK' else 'ADVERTENCIA' end,
    case when not exists (select 1 from col where t = 'pacientes' and c = 'telefono_digitos') then 'No existe; se creará (calculada).'
         when (select v from d where id = 'telefono_digitos_generada')::int = 1 then 'Ya existe como columna calculada.'
         else 'Existe pero NO es calculada: la búsqueda por teléfono puede no funcionar.' end,
    'NO'
  union all
  select 309, '3. Conflictos', 'Vistas que dependen de pacientes',
    case when exists (select 1 from information_schema.view_table_usage where table_schema = 'public' and table_name = 'pacientes' and view_name <> 'pacientes_clinicos') then 'ADVERTENCIA' else 'OK' end,
    coalesce('Revisar (pueden fallar o exponer columnas clínicas): ' || (select string_agg(distinct view_schema || '.' || view_name, ', ') from information_schema.view_table_usage where table_schema = 'public' and table_name = 'pacientes' and view_name <> 'pacientes_clinicos'), 'Ninguna.'),
    'NO'
  union all
  select 310, '3. Conflictos', 'Funciones invoker que leen columnas clínicas de pacientes',
    case when exists (select 1 from fun where not definer and f not in (select f from mias) and src ~* '\m(alergias|antecedentes_personales|antecedentes_familiares|medicamentos_actuales)\M' and src ~* '\mpacientes\M') then 'ADVERTENCIA' else 'OK' end,
    coalesce('Fallarían para los usuarios tras quitar el acceso directo a esas columnas: ' || (select string_agg(f, ', ') from fun where not definer and f not in (select f from mias) and src ~* '\m(alergias|antecedentes_personales|antecedentes_familiares|medicamentos_actuales)\M' and src ~* '\mpacientes\M'), 'Ninguna.'),
    'NO'
  union all
  select 311, '3. Conflictos', 'Funciones security definer que tocan datos clínicos sin parámetro de consulta/paciente',
    case when exists (select 1 from fun where definer and f not in (select f from mias) and args !~ 'p_(consulta|paciente)_id uuid'
                      and exists (select 1 from clin where src ~* ('\m' || clin.t || '\M'))) then 'ADVERTENCIA' else 'OK' end,
    coalesce('El instalador no les agrega control de acceso; revisar: ' || (select string_agg(f || '(' || args || ')', ', ') from fun where definer and f not in (select f from mias) and args !~ 'p_(consulta|paciente)_id uuid'
                      and exists (select 1 from clin where src ~* ('\m' || clin.t || '\M'))),
             'Ninguna. Funciones definer con consulta/paciente que se protegerán: ' || coalesce((select string_agg(f, ', ') from fun where definer and args ~ 'p_(consulta|paciente)_id uuid'), 'ninguna') || '.'),
    'NO'
  union all
  select 312, '3. Conflictos', 'Tablas clínicas que se protegerán (detección automática)',
    case when exists (select 1 from clin c2 where exists (select 1 from col where t = c2.t and c in ('paciente_id', 'consulta_id', 'formula_id') and tipo <> 'uuid')) then 'ERROR' else 'OK' end,
    (select count(*) from clin) || ' tablas: ' || (select string_agg(t, ', ' order by t) from clin)
    || coalesce('. Claves que NO son uuid (la regla fallaría): ' || (select string_agg(x.t || '.' || x.c || ' (' || x.tipo || ')', ', ') from col x join clin c2 on c2.t = x.t where x.c in ('paciente_id', 'consulta_id', 'formula_id') and x.tipo <> 'uuid'), ''),
    case when exists (select 1 from clin c2 where exists (select 1 from col where t = c2.t and c in ('paciente_id', 'consulta_id', 'formula_id') and tipo <> 'uuid')) then 'SÍ' else 'NO' end
  union all
  select 313, '3. Conflictos', 'Permisos de anon (sin sesión) sobre tablas clínicas hoy',
    case when not exists (select 1 from pg_roles where rolname = 'anon') then 'NO VERIFICABLE'
         when exists (select 1 from clin where has_table_privilege('anon', 'public.' || quote_ident(t), 'SELECT')) then 'ADVERTENCIA' else 'OK' end,
    case when not exists (select 1 from pg_roles where rolname = 'anon') then 'No existe el rol anon.' else
    case when exists (select 1 from clin where has_table_privilege('anon', 'public.' || quote_ident(t), 'SELECT'))
         then 'anon tiene SELECT en ' || (select count(*) from clin where has_table_privilege('anon', 'public.' || quote_ident(t), 'SELECT')) || ' tablas clínicas (el instalador lo revoca).'
         else 'Sin permisos de anon sobre tablas clínicas.' end end,
    'NO'

  -- ===== 4. Storage =====
  union all
  select 401, '4. Storage', 'Tabla storage.objects y RLS',
    case when (select st_objects from ref) is null then 'NO VERIFICABLE'
         when not (select relrowsecurity from pg_class where oid = (select st_objects from ref)) then 'ERROR' else 'OK' end,
    case when (select st_objects from ref) is null and to_regnamespace('storage') is not null then 'Sin permiso para leer Storage con este usuario.'
         when (select st_objects from ref) is null then 'No existe el esquema de Storage.'
         else 'RLS ' || case when (select relrowsecurity from pg_class where oid = (select st_objects from ref)) then 'activa' else 'INACTIVA' end
              || '; políticas existentes: ' || coalesce((select string_agg(policyname, ', ') from pg_policies where schemaname = 'storage' and tablename = 'objects'), 'ninguna') || '.' end,
    case when (select st_objects from ref) is not null and not (select relrowsecurity from pg_class where oid = (select st_objects from ref)) then 'SÍ' else 'NO' end
  union all
  select 402, '4. Storage', 'Permiso para crear la política de archivos clínicos',
    case when (select st_objects from ref) is null then 'NO VERIFICABLE'
         when pg_has_role(current_user, (select pg_get_userbyid(relowner) from pg_class where oid = (select st_objects from ref)), 'USAGE') then 'OK' else 'ERROR' end,
    case when (select st_objects from ref) is null then 'Sin Storage.'
         else 'Dueño de storage.objects: ' || (select pg_get_userbyid(relowner) from pg_class where oid = (select st_objects from ref))
              || '; usuario actual: ' || current_user
              || case when pg_has_role(current_user, (select pg_get_userbyid(relowner) from pg_class where oid = (select st_objects from ref)), 'USAGE')
                      then ' (puede crear políticas).' else ' (NO puede crear políticas: el instalador fallará y se revertirá).' end end,
    case when (select st_objects from ref) is not null and not pg_has_role(current_user, (select pg_get_userbyid(relowner) from pg_class where oid = (select st_objects from ref)), 'USAGE') then 'SÍ' else 'NO' end
  union all
  select 403, '4. Storage', 'Buckets públicos',
    case when not (select cond from d where id = 'st_buckets_publicos') then 'NO VERIFICABLE'
         when (select v from d where id = 'st_buckets_clin_publicos') is not null then 'ADVERTENCIA' else 'OK' end,
    case when not (select cond from d where id = 'st_buckets_publicos') then 'No se puede leer storage.buckets.'
         else 'Buckets: ' || (select v from d where id = 'st_buckets_total') || '; públicos: ' || coalesce((select v from d where id = 'st_buckets_publicos'), 'ninguno')
              || coalesce('. CLÍNICOS PÚBLICOS (cualquiera con el enlace los ve; el instalador los hará privados): ' || (select v from d where id = 'st_buckets_clin_publicos'), '') || '.' end,
    'NO'
  union all
  select 404, '4. Storage', 'Archivos clínicos con ruta <consultorio>/<paciente>/…',
    case when not (select cond from d where id = 'st_rutas_invalidas') then 'NO VERIFICABLE'
         when (select v from d where id = 'st_rutas_invalidas')::int > 0 then 'ADVERTENCIA' else 'OK' end,
    case when not (select cond from d where id = 'st_rutas_invalidas') then 'No se puede leer storage.objects.'
         else 'Archivos por bucket: ' || coalesce((select v from d where id = 'st_objetos'), 'ninguno')
              || '. Con ruta no reconocida en buckets clínicos: ' || (select v from d where id = 'st_rutas_invalidas')
              || case when (select v from d where id = 'st_rutas_invalidas')::int > 0 then ' (quedarán accesibles sólo con la clave de servicio).' else '.' end end,
    'NO'

  -- ===== 5. Historial de migraciones =====
  union all
  select 501, '5. Historial', 'Historial de migraciones de Supabase',
    case when (select hist from ref) is null and to_regnamespace('supabase_migrations') is not null
              and not coalesce(has_schema_privilege(to_regnamespace('supabase_migrations'), 'USAGE'), false) then 'NO VERIFICABLE'
         when (select hist from ref) is null then 'ADVERTENCIA'
         when not (select ok from hist_ok) then 'NO VERIFICABLE' else 'OK' end,
    case when (select hist from ref) is null and to_regnamespace('supabase_migrations') is not null
              and not coalesce(has_schema_privilege(to_regnamespace('supabase_migrations'), 'USAGE'), false) then 'Sin permiso para leer el historial.'
         when (select hist from ref) is null
           then 'No existe (nunca se usó el CLI de Supabase). Las migraciones se aplicaron a mano; el instalador no registra historial.'
         when not (select ok from hist_ok) then 'Sin permiso de lectura.'
         else (select v from d where id = 'hist_total') || ' migraciones registradas; última: ' || coalesce((select v from d where id = 'hist_ultima'), '—') || '.' end,
    'NO'
  union all
  select 502, '5. Historial', 'Migraciones del repositorio ausentes en el historial',
    case when not (select ok from hist_ok) then 'NO VERIFICABLE'
         when (select v from d where id = 'hist_repo_faltan') is not null then 'ADVERTENCIA' else 'OK' end,
    case when not (select ok from hist_ok) then 'Sin historial: no se puede comparar.'
         else coalesce('No registradas: ' || (select v from d where id = 'hist_repo_faltan') || '. Si se usa `supabase db push`, intentaría aplicarlas: verificar antes.', 'Todas registradas.') end,
    'NO'
  union all
  select 503, '5. Historial', 'Las cinco migraciones pendientes',
    case when not (select ok from hist_ok) then 'NO VERIFICABLE'
         when (select v from d where id = 'hist_pendientes_ya') is null then 'OK' else 'ADVERTENCIA' end,
    case when not (select ok from hist_ok) then 'Sin historial.'
         when (select v from d where id = 'hist_pendientes_ya') is null then 'Ninguna aplicada todavía.'
         else 'Ya registradas: ' || (select v from d where id = 'hist_pendientes_ya') || ' (instalación previa; reejecutar es seguro).' end,
    'NO'

  -- ===== 6. Agenda: profesionales, servicios, precios, registros =====
  union all
  select 601, '6. Datos de agenda', 'Profesionales y servicios',
    case when to_regclass('public.tenants') is null then 'NO VERIFICABLE'
         when not (select cond from d where id = 'prof_dup') then 'OK'
         when (select v from d where id = 'prof_dup')::int > 0 or coalesce((select v from d where id = 'serv_dup')::int, 0) > 0 then 'ERROR' else 'OK' end,
    case when not (select cond from d where id = 'prof_dup')
           then 'La agenda no está instalada: se crearán 11 profesionales y 12 servicios por consultorio (' || coalesce((select v from d where id = 'consultorios'), '?') || ' consultorios).'
         else (select v from d where id = 'n_prof') || ' profesionales, ' || coalesce((select v from d where id = 'n_serv'), '0') || ' servicios. Duplicados: profesionales '
              || (select v from d where id = 'prof_dup') || ', servicios ' || coalesce((select v from d where id = 'serv_dup'), '0') || '. Los precios existentes no se modifican.' end,
    case when coalesce((select v from d where id = 'prof_dup')::int, 0) > 0 or coalesce((select v from d where id = 'serv_dup')::int, 0) > 0 then 'SÍ' else 'NO' end
  union all
  select 602, '6. Datos de agenda', 'Turnos superpuestos y cobros mayores al precio',
    case when not (select cond from d where id = 'turnos_superpuestos') then 'OK'
         when (select v from d where id = 'turnos_superpuestos')::int > 0 then 'ERROR'
         when coalesce((select v from d where id = 'cobros_excedidos')::int, 0) > 0 then 'ADVERTENCIA' else 'OK' end,
    case when not (select cond from d where id = 'turnos_superpuestos') then 'Sin turnos (instalación nueva).'
         else (select v from d where id = 'n_turnos') || ' turnos; superpuestos: ' || (select v from d where id = 'turnos_superpuestos')
              || '; turnos con cobros mayores al precio: ' || coalesce((select v from d where id = 'cobros_excedidos'), '0') || '.' end,
    case when coalesce((select v from d where id = 'turnos_superpuestos')::int, 0) > 0 then 'SÍ' else 'NO' end

  -- ===== 7. Riesgos de pérdida de datos / incompatibilidad clínica =====
  union all
  select 701, '7. Riesgos', 'Volumen de datos clínicos (sólo cantidades, para comparar después)',
    case when (select v from d where id = 'n_pacientes') is null then 'NO VERIFICABLE' else 'OK' end,
    'Pacientes: ' || coalesce((select v from d where id = 'n_pacientes'), '?') || '; historias clínicas: ' || coalesce((select v from d where id = 'n_historias'), '?')
    || '; consultas: ' || coalesce((select v from d where id = 'n_consultas'), '?') || '; tamaño de la base: ' || pg_size_pretty(pg_database_size(current_database()))
    || '. El instalador exige que estos datos queden idénticos o se revierte.',
    'NO'
  union all
  select 702, '7. Riesgos', 'Fórmulas y asignaciones de fase (error previo del trigger de auditoría)',
    case when coalesce((select v from d where id = 'n_formulas')::int, 0) + coalesce((select v from d where id = 'n_fase_asig')::int, 0) = 0 then 'OK' else 'ADVERTENCIA' end,
    'formulas: ' || coalesce((select v from d where id = 'n_formulas'), '?') || '; fase_asignaciones: ' || coalesce((select v from d where id = 'n_fase_asig'), '?')
    || case when coalesce((select v from d where id = 'n_formulas')::int, 0) + coalesce((select v from d where id = 'n_fase_asig')::int, 0) = 0
            then '. Vacías, coherente con el error del trigger que el instalador corrige.'
            else '. Tienen registros: el trigger de auditoría difiere del repositorio; revisar fn_auditoria antes de instalar.' end,
    'NO'
  union all
  select 703, '7. Riesgos', 'Registros de auditoría clínica sin consultorio',
    case when coalesce((select v from d where id = 'auditlog_sin_consultorio')::int, 0) > 0 then 'ADVERTENCIA' else 'OK' end,
    coalesce((select v from d where id = 'auditlog_sin_consultorio'), '?') || ' registros de auditoria_log sin consultorio: tras instalar sólo se verán con la clave de servicio (no se borran).',
    'NO'
  union all
  select 704, '7. Riesgos', 'Triggers existentes en pacientes',
    'OK',
    coalesce((select string_agg(tgname, ', ') from pg_trigger where tgrelid = to_regclass('public.pacientes') and not tgisinternal), 'ninguno')
    || '. El instalador agrega una columna calculada y no modifica filas de pacientes.',
    'NO'
  union all
  select 705, '7. Riesgos', 'Tiempo real (Realtime) sobre tablas clínicas',
    case when exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename in (select t from clin union select 'pacientes')) then 'ADVERTENCIA' else 'OK' end,
    coalesce('Publicadas: ' || (select string_agg(tablename, ', ') from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename in (select t from clin union select 'pacientes'))
             || '. Realtime respeta RLS, pero conviene no publicar datos clínicos.', 'Ninguna tabla clínica publicada.'),
    'NO'
)
select orden as "#", area, verificacion, estado, detalle,
       case impide when 'SÍ' then 'SÍ – corregir antes de instalar' else 'no' end as impide_instalar
from (
  select 0 as orden, '0. RESUMEN' as area,
    'Resultado del diagnóstico' as verificacion,
    case when exists (select 1 from chk where impide = 'SÍ') then 'ERROR'
         when exists (select 1 from chk where estado in ('ERROR', 'ADVERTENCIA')) then 'ADVERTENCIA' else 'OK' end as estado,
    (select count(*) from chk where estado = 'OK') || ' OK · ' || (select count(*) from chk where estado = 'ADVERTENCIA') || ' advertencias · '
    || (select count(*) from chk where estado = 'ERROR') || ' errores · ' || (select count(*) from chk where estado = 'NO VERIFICABLE') || ' no verificables. '
    || case when exists (select 1 from chk where impide = 'SÍ') then 'NO instalar todavía: corregir las filas marcadas "SÍ".'
            else 'Nada impide ejecutar el instalador. Revisar las advertencias.' end as detalle,
    case when exists (select 1 from chk where impide = 'SÍ') then 'SÍ' else 'NO' end as impide
  union all
  select * from chk
) r
order by orden;
