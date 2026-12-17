/**
 * Columnas de `pacientes` según su nivel de confidencialidad.
 *
 * Las clínicas NO se pueden leer ni escribir directamente en la tabla
 * `pacientes` (la base les quitó el permiso a todos los usuarios). Se leen
 * y editan sólo por la vista `pacientes_clinicos`, que devuelve filas
 * únicamente a administración y al médico tratante autorizado.
 * Ver supabase/migrations/20261217170000_seguridad_clinica.sql.
 */
export const CAMPOS_CLINICOS_PACIENTE = [
  'motivo_consulta',
  'antecedentes_personales',
  'antecedentes_familiares',
  'medicamentos_actuales',
  'alergias',
  'observaciones',
] as const;

export type CampoClinicoPaciente = (typeof CAMPOS_CLINICOS_PACIENTE)[number];

/** Columnas administrativas (las que ve también secretaría) */
export const COLUMNAS_ADMINISTRATIVAS_PACIENTE =
  'id, tenant_id, nombre, apellido, edad, sexo, ci, documento, telefono, fecha_nacimiento, correo, direccion, ciudad, ocupacion, deleted_at, created_at, updated_at';

/** Separa una fila (o un objeto de actualización) en parte administrativa y clínica */
export function separarCamposClinicos<T extends Record<string, unknown>>(fila: T) {
  const administrativo: Record<string, unknown> = {};
  const clinico: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(fila)) {
    if ((CAMPOS_CLINICOS_PACIENTE as readonly string[]).includes(k)) clinico[k] = v;
    else administrativo[k] = v;
  }
  return { administrativo, clinico };
}
