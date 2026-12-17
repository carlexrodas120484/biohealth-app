'use client';

import { createBrowserClient } from '@supabase/ssr';
import type { SupabaseClient } from '@supabase/supabase-js';

let cliente: SupabaseClient | null = null;

/**
 * Cliente de navegador para la agenda. Usa la sesión del usuario (cookie),
 * así que todas las consultas pasan por Row Level Security.
 * Sin tipado generado: las tablas de la agenda se tipan en lib/agenda/tipos.ts.
 */
export function db(): SupabaseClient {
  if (!cliente) {
    cliente = createBrowserClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!);
  }
  return cliente;
}

export const SELECT_TURNO =
  'id, profesional_id, paciente_id, servicio_id, inicio, fin, estado, motivo, notas, precio, precio_lista, porcentaje_profesional, confirmacion_enviada_at, recordatorio_enviado_at, pacientes(id, nombre, apellido, documento, telefono), pagos(id, monto, tipo, anulado, metodo, liquidacion_id)';
