'use client';

import { db } from './db';
import { nombrePaciente } from './formato';
import type { ConfigAgenda, EstadoTurno, MetodoPago, Profesional, Turno } from './tipos';
import { linkWhatsApp, renderPlantilla } from './whatsapp';

export function mensajeWhatsApp(tipo: 'confirmacion' | 'recordatorio', turno: Turno, prof: Profesional | undefined, config: ConfigAgenda | null) {
  const plantilla = tipo === 'confirmacion'
    ? config?.plantilla_confirmacion ?? 'Hola {paciente}, su turno con {profesional} es el {fecha} a las {hora}. ¿Confirma su asistencia?'
    : config?.plantilla_recordatorio ?? 'Hola {paciente}, le recordamos su turno con {profesional} el {fecha} a las {hora}.';
  return renderPlantilla(plantilla, {
    paciente: nombrePaciente(turno.pacientes),
    profesional: prof?.nombre ?? '',
    inicio: turno.inicio,
    clinica: config?.nombre_clinica ?? 'BioHealth – Medicina Avanzada',
    direccion: config?.direccion ?? '',
  });
}

/**
 * Abre WhatsApp con el mensaje listo y registra el envío manual.
 * La ventana se abre ANTES de cualquier await (Safari de iPhone bloquea
 * ventanas abiertas después de una operación asíncrona).
 */
export function enviarWhatsApp(
  tipo: 'confirmacion' | 'recordatorio', turno: Turno, prof: Profesional | undefined, config: ConfigAgenda | null,
): { ok: boolean; promesa: Promise<void> } {
  const url = linkWhatsApp(turno.pacientes?.telefono, mensajeWhatsApp(tipo, turno, prof, config));
  if (!url) return { ok: false, promesa: Promise.resolve() };
  window.open(url, '_blank', 'noopener');
  const campo = tipo === 'confirmacion' ? 'confirmacion_enviada_at' : 'recordatorio_enviado_at';
  const promesa = (async () => {
    const s = db();
    await s.from('turnos').update({ [campo]: new Date().toISOString() }).eq('id', turno.id);
    await s.from('recordatorios_log').insert({ turno_id: turno.id, tipo, canal: 'manual', estado: 'enviado' });
  })();
  return { ok: true, promesa };
}

export async function cambiarEstado(turnoId: string, estado: EstadoTurno) {
  return db().from('turnos').update({ estado }).eq('id', turnoId);
}

export async function registrarPago(p: {
  turno_id: string | null; paciente_id: string; profesional_id: string; monto: number;
  metodo: MetodoPago; tipo: 'sena' | 'pago'; referencia?: string | null;
}) {
  return db().from('pagos').insert({ ...p, referencia: p.referencia || null });
}
