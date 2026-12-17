export type EstadoTurno = 'por_confirmar' | 'confirmado' | 'en_espera' | 'atendido' | 'cancelado' | 'ausente';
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
  especialidad: string;
  porcentaje_profesional: number;
  porcentaje_biohealth: number;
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
  cierre_id?: string | null;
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
  /** precio del servicio al agendar (referencia del ajuste excepcional) */
  precio_lista: number | null;
  /** % del profesional congelado al agendar */
  porcentaje_profesional: number | null;
  confirmacion_enviada_at: string | null;
  recordatorio_enviado_at: string | null;
  pacientes?: PacienteMini | null;
  pagos?: Pick<Pago, 'id' | 'monto' | 'tipo' | 'anulado' | 'metodo' | 'liquidacion_id'>[];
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
export function saldoTurno(t: Pick<Turno, 'precio' | 'pagos'>): { pagado: number; senas: number; saldo: number } {
  const validos = (t.pagos ?? []).filter(p => !p.anulado);
  const pagado = validos.reduce((s, p) => s + Number(p.monto), 0);
  const senas = validos.filter(p => p.tipo === 'sena').reduce((s, p) => s + Number(p.monto), 0);
  return { pagado, senas, saldo: Math.max(0, Number(t.precio) - pagado) };
}

/** Parte del profesional y de BioHealth sobre un monto, con el % indicado */
export function repartir(monto: number, porcentajeProfesional: number): { profesional: number; biohealth: number } {
  const profesional = Math.round((Number(monto) * Number(porcentajeProfesional)) / 100);
  return { profesional, biohealth: Number(monto) - profesional };
}
