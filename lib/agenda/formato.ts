import type { EstadoTurno, MetodoPago } from './tipos';

/** 'Gs. 150.000' */
export function gs(n: number | null | undefined): string {
  const v = Math.round(Number(n ?? 0));
  return (v < 0 ? '-' : '') + 'Gs. ' + Math.abs(v).toString().replace(/\B(?=(\d{3})+(?!\d))/g, '.');
}

/** Lee '150.000', 'Gs 150000', '150 000' → 150000 */
export function leerGs(s: string): number {
  const n = parseInt(String(s).replace(/\D/g, ''), 10);
  return Number.isFinite(n) ? n : 0;
}

export const ESTADOS: Record<EstadoTurno | 'libre', { label: string; clase: string; punto: string }> = {
  libre:         { label: 'Libre',         clase: 'bg-white text-grafito-soft border-dashed border-linea-fuerte', punto: 'bg-white border border-linea-fuerte' },
  por_confirmar: { label: 'Por confirmar', clase: 'bg-estado-pendiente-bg text-estado-pendiente border-estado-pendiente/25', punto: 'bg-estado-pendiente' },
  confirmado:    { label: 'Confirmado',    clase: 'bg-estado-confirmado-bg text-estado-confirmado border-estado-confirmado/25', punto: 'bg-estado-confirmado' },
  en_espera:     { label: 'En sala de espera', clase: 'bg-estado-espera-bg text-estado-espera border-estado-espera/25', punto: 'bg-estado-espera' },
  atendido:      { label: 'Atendido',      clase: 'bg-estado-atendido-bg text-estado-atendido border-estado-atendido/25', punto: 'bg-estado-atendido' },
  cancelado:     { label: 'Cancelado',     clase: 'bg-estado-cancelado-bg text-estado-cancelado border-estado-cancelado/25', punto: 'bg-estado-cancelado' },
  ausente:       { label: 'Ausente',       clase: 'bg-estado-ausente-bg text-estado-ausente border-estado-ausente/25', punto: 'bg-estado-ausente' },
};

export const METODOS: Record<MetodoPago, string> = {
  efectivo: 'Efectivo',
  transferencia: 'Transferencia',
  tarjeta: 'Tarjeta',
  qr: 'QR',
};

export function nombrePaciente(p: { nombre?: string | null; apellido?: string | null } | null | undefined): string {
  if (!p) return '—';
  return `${p.nombre ?? ''} ${p.apellido ?? ''}`.trim() || '—';
}

/** Traduce errores de Postgres/Supabase a mensajes claros para secretaría */
export function mensajeError(e: { code?: string; message?: string } | null | undefined): string {
  if (!e) return 'Ocurrió un error.';
  if (e.code === '23P01') {
    if (e.message?.includes('paciente')) return 'Este paciente ya tiene otro turno en ese mismo horario.';
    return 'Ese horario ya está ocupado para este profesional.';
  }
  if (e.code === '23503' && e.message?.includes('desactiv')) return e.message;
  if (e.code === '23505') return 'Ya existe un registro con esos datos (¿cédula repetida?).';
  if (e.code === '42501') return 'Tu usuario no tiene permiso para esta acción.';
  return e.message ?? 'Ocurrió un error.';
}
