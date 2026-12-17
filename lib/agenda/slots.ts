import type { EstadoTurno, Horario, Jornada, Profesional, Turno } from './tipos';
import { diaSemanaISO, hhmm, instantePY, minutos } from './tiempo';

export interface Bloque { inicio: number; fin: number; origen: 'semanal' | 'jornada'; nota?: string | null }

export interface Slot {
  hora: string;
  inicio: string; // ISO UTC
  estado: EstadoTurno | 'libre';
  turno?: Turno;
  /** el turno empezó en un slot anterior y sigue ocupando éste */
  continuacion?: boolean;
  /** turno fuera del horario habitual (sobreturno) */
  extra?: boolean;
}

/** Bloques de atención del profesional en esa fecha (horario semanal + jornadas puntuales) */
export function bloquesDelDia(profId: string, fecha: string, horarios: Horario[], jornadas: Jornada[]): Bloque[] {
  const dia = diaSemanaISO(fecha);
  const b: Bloque[] = [
    ...horarios
      .filter(h => h.profesional_id === profId && h.activo && h.dia_semana === dia)
      .map(h => ({ inicio: minutos(h.hora_inicio), fin: minutos(h.hora_fin), origen: 'semanal' as const })),
    ...jornadas
      .filter(j => j.profesional_id === profId && j.fecha === fecha)
      .map(j => ({ inicio: minutos(j.hora_inicio), fin: minutos(j.hora_fin), origen: 'jornada' as const, nota: j.nota })),
  ];
  return b.sort((a, c) => a.inicio - c.inicio);
}

/** Texto '08:00–12:00 · 15:00–19:00' */
export function textoHorario(bloques: Bloque[]): string {
  return bloques.map(b => `${hhmm(b.inicio)}–${hhmm(b.fin)}`).join(' · ');
}

/**
 * Arma la grilla de horarios de un profesional para una fecha.
 * - Slots cada `intervalo` minutos dentro de sus bloques de atención.
 * - Un turno ocupa todos los slots que pisa (ej. ecografía de 60 min).
 * - Turnos cancelados no ocupan el horario; se muestran aparte.
 * - Turnos fuera de horario aparecen igual, marcados como extra.
 */
export function generarSlots(fecha: string, bloques: Bloque[], turnos: Turno[], intervalo = 30): Slot[] {
  const activos = turnos.filter(t => t.estado !== 'cancelado').sort((a, b) => a.inicio.localeCompare(b.inicio));
  const mapa = new Map<string, Slot>();

  for (const b of bloques) {
    for (let m = b.inicio; m + intervalo <= b.fin; m += intervalo) {
      const hora = hhmm(m);
      if (!mapa.has(hora)) mapa.set(hora, { hora, inicio: instantePY(fecha, hora).toISOString(), estado: 'libre' });
    }
  }

  for (const t of activos) {
    const ini = new Date(t.inicio).getTime();
    const fin = new Date(t.fin).getTime();
    let primero = true;
    let tocoAlguno = false;
    for (const s of Array.from(mapa.values())) {
      const sIni = new Date(s.inicio).getTime();
      const sFin = sIni + intervalo * 60000;
      if (sIni < fin && sFin > ini) {
        tocoAlguno = true;
        if (s.estado === 'libre') {
          Object.assign(s, { estado: t.estado, turno: t, continuacion: !primero && sIni > ini });
        }
        primero = false;
      }
    }
    if (!tocoAlguno) {
      // sobreturno fuera del horario cargado
      const hora = new Intl.DateTimeFormat('en-GB', { timeZone: 'America/Asuncion', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date(t.inicio));
      mapa.set(hora + '#' + t.id, { hora, inicio: t.inicio, estado: t.estado, turno: t, extra: true });
    }
  }

  return Array.from(mapa.values()).sort((a, b) => a.inicio.localeCompare(b.inicio));
}

/** Profesionales que atienden ese día o que tienen turnos ese día */
export function profesionalesDelDia(
  fecha: string, profesionales: Profesional[], horarios: Horario[], jornadas: Jornada[], turnos: Turno[],
): Profesional[] {
  return profesionales.filter(p =>
    p.activo && (bloquesDelDia(p.id, fecha, horarios, jornadas).length > 0 || turnos.some(t => t.profesional_id === p.id)),
  );
}
