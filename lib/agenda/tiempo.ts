/**
 * Fechas y horas de la agenda, siempre en America/Asuncion, sin importar
 * la zona horaria del celular o del servidor (Vercel corre en UTC).
 */
export const ZONA = 'America/Asuncion';

const fmtPartes = new Intl.DateTimeFormat('en-CA', {
  timeZone: ZONA,
  year: 'numeric', month: '2-digit', day: '2-digit',
  hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
});

function partes(d: Date) {
  const o: Record<string, string> = {};
  for (const p of fmtPartes.formatToParts(d)) o[p.type] = p.value;
  return o;
}

/** 'YYYY-MM-DD' de un instante, en Asunción */
export function fechaPY(d: Date = new Date()): string {
  const p = partes(d);
  return `${p.year}-${p.month}-${p.day}`;
}

/** 'HH:MM' de un instante, en Asunción */
export function horaPY(d: Date | string): string {
  const p = partes(typeof d === 'string' ? new Date(d) : d);
  return `${p.hour}:${p.minute}`;
}

/** Diferencia (minutos) entre la hora local de Asunción y UTC en ese instante */
function offsetMin(d: Date): number {
  const p = partes(d);
  const comoUTC = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second);
  return Math.round((comoUTC - d.getTime()) / 60000);
}

/** Instante real de una fecha + hora de pared en Asunción */
export function instantePY(fecha: string, hora: string): Date {
  const [y, m, d] = fecha.split('-').map(Number);
  const [hh, mm] = hora.split(':').map(Number);
  const ingenuo = Date.UTC(y, m - 1, d, hh, mm);
  let t = ingenuo - offsetMin(new Date(ingenuo)) * 60000;
  t = ingenuo - offsetMin(new Date(t)) * 60000; // segunda pasada por cambios de horario
  return new Date(t);
}

/** Rango [inicio, fin) de un día de Asunción, en ISO UTC (para consultas) */
export function rangoDia(fecha: string): { desde: string; hasta: string } {
  return { desde: instantePY(fecha, '00:00').toISOString(), hasta: instantePY(sumarDias(fecha, 1), '00:00').toISOString() };
}

export function sumarDias(fecha: string, n: number): string {
  const [y, m, d] = fecha.split('-').map(Number);
  const t = new Date(Date.UTC(y, m - 1, d + n));
  return t.toISOString().slice(0, 10);
}

/** Día de la semana ISO (1 = lunes … 7 = domingo) de una fecha calendario */
export function diaSemanaISO(fecha: string): number {
  const [y, m, d] = fecha.split('-').map(Number);
  const w = new Date(Date.UTC(y, m - 1, d)).getUTCDay();
  return w === 0 ? 7 : w;
}

/** Lunes de la semana de esa fecha */
export function lunesDe(fecha: string): string {
  return sumarDias(fecha, 1 - diaSemanaISO(fecha));
}

export const DIAS = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
export const DIAS_CORTOS = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];

/** 'Lunes 21 de diciembre' */
export function fechaLarga(fecha: string): string {
  const [, m, d] = fecha.split('-').map(Number);
  return `${DIAS[diaSemanaISO(fecha) - 1]} ${d} de ${MESES[m - 1]}`;
}

/** '21/12/2026' */
export function fechaCorta(fecha: string): string {
  const [y, m, d] = fecha.split('-');
  return `${d}/${m}/${y}`;
}

export function minutos(hora: string): number {
  const [h, m] = hora.slice(0, 5).split(':').map(Number);
  return h * 60 + m;
}

export function hhmm(min: number): string {
  return `${String(Math.floor(min / 60)).padStart(2, '0')}:${String(min % 60).padStart(2, '0')}`;
}
