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
