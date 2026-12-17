export type EstadoTurno = 'por_confirmar' | 'confirmado' | 'atendido' | 'cancelado' | 'ausente';
export type MetodoPago = 'efectivo' | 'transferencia' | 'tarjeta' | 'qr';
export type RolAgenda = 'admin' | 'secretaria' | 'profesional';

export interface Profesional {
  id: string;
  nombre: string;
  especialidad: string;
  telefono: string | null;
  color: string;
  precio_consulta: number;
  duracion_min: number;
  porcentaje_profesional: number;
  orden: number;
  activo: boolean;
  usuario_id: string | null;
}

export interface Horario {
  id: string;
  profesional_id: string;
  dia_semana: number;
  hora_inicio: string;
  hora_fin: string;
  activo: boolean;
}

export interface Jornada {
  id: string;
  profesional_id: string;
  fecha: string;
  hora_inicio: string;
  hora_fin: string;
  nota: string | null;
}

export interface Servicio {
  id: string;
  profesional_id: string | null;
  nombre: string;
  precio: number;
  duracion_min: number;
  porcentaje_profesional: number | null;
  activo: boolean;
}

export interface PacienteMini {
  id: string;
  nombre: string;
  apellido: string | null;
  documento: string | null;
  telefono: string | null;
}

export interface Pago {
  id: string;
  turno_id: string | null;
  paciente_id: string;
  profesional_id: string;
  monto: number;
  metodo: MetodoPago;
  tipo: 'sena' | 'pago';
  porcentaje_profesional: number;
  referencia: string | null;
  fecha: string;
  anulado: boolean;
  anulado_motivo: string | null;
  liquidacion_id: string | null;
}

export interface Turno {
  id: string;
  profesional_id: string;
  paciente_id: string;
  servicio_id: string | null;
  inicio: string;
  fin: string;
  estado: EstadoTurno;
  motivo: string | null;
  notas: string | null;
  precio: number;
  confirmacion_enviada_at: string | null;
  recordatorio_enviado_at: string | null;
  pacientes?: PacienteMini | null;
  pagos?: Pick<Pago, 'id' | 'monto' | 'tipo' | 'anulado' | 'metodo'>[];
}

export interface ConfigAgenda {
  tenant_id: string;
  nombre_clinica: string;
  direccion: string;
  telefono_whatsapp: string;
  intervalo_min: number;
  recordatorio_auto: boolean;
  recordatorio_horas: number;
  plantilla_confirmacion: string;
  plantilla_recordatorio: string;
  whatsapp_phone_number_id: string | null;
  whatsapp_template_recordatorio: string | null;
  whatsapp_template_idioma: string;
}

export interface Sesion {
  usuarioId: string;
  nombre: string;
  email: string;
  rol: RolAgenda;
  tenantId: string;
  profesionalId: string | null;
}

/** Cobrado (sin anulados) y saldo de un turno */
export function saldoTurno(t: Pick<Turno, 'precio' | 'pagos'>): { pagado: number; saldo: number } {
  const pagado = (t.pagos ?? []).filter(p => !p.anulado).reduce((s, p) => s + Number(p.monto), 0);
  return { pagado, saldo: Math.max(0, Number(t.precio) - pagado) };
}
