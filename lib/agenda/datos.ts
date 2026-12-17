'use client';

import { db, SELECT_TURNO } from './db';
import type { ConfigAgenda, Horario, Jornada, PacienteMini, Profesional, Servicio, Turno } from './tipos';

export interface Catalogo {
  profesionales: Profesional[];
  horarios: Horario[];
  servicios: Servicio[];
  config: ConfigAgenda | null;
}

let cacheCatalogo: { t: number; data: Catalogo } | null = null;

export function invalidarCatalogo() {
  cacheCatalogo = null;
}

/** Profesionales, horarios, servicios y configuración (caché de 60 s) */
export async function cargarCatalogo(forzar = false): Promise<Catalogo> {
  if (!forzar && cacheCatalogo && Date.now() - cacheCatalogo.t < 60_000) return cacheCatalogo.data;
  const s = db();
  const [p, h, sv, c] = await Promise.all([
    s.from('profesionales').select('*').order('orden').order('nombre'),
    s.from('profesional_horarios').select('*').order('dia_semana').order('hora_inicio'),
    s.from('servicios').select('*').order('nombre'),
    s.from('config_agenda').select('*').maybeSingle(),
  ]);
  const data: Catalogo = {
    profesionales: (p.data ?? []) as Profesional[],
    horarios: (h.data ?? []) as Horario[],
    servicios: (sv.data ?? []) as Servicio[],
    config: (c.data ?? null) as ConfigAgenda | null,
  };
  cacheCatalogo = { t: Date.now(), data };
  return data;
}

export async function cargarJornadas(desde: string, hasta: string): Promise<Jornada[]> {
  const { data } = await db().from('profesional_jornadas').select('*').gte('fecha', desde).lte('fecha', hasta).order('fecha');
  return (data ?? []) as Jornada[];
}

/** Turnos que empiezan en [desdeISO, hastaISO) con paciente y pagos */
export async function cargarTurnos(desdeISO: string, hastaISO: string): Promise<Turno[]> {
  const { data, error } = await db()
    .from('turnos').select(SELECT_TURNO)
    .gte('inicio', desdeISO).lt('inicio', hastaISO)
    .order('inicio');
  if (error) throw error;
  return (data ?? []) as unknown as Turno[];
}

function limpiar(q: string) {
  return q.replace(/[,%()*.:]/g, ' ').trim();
}

/** Búsqueda por nombre, apellido, cédula o teléfono (cada palabra debe coincidir) */
export async function buscarPacientes(q: string, limite = 12): Promise<PacienteMini[]> {
  let consulta = db().from('pacientes').select('id, nombre, apellido, documento, telefono').is('deleted_at', null);
  const palabras = limpiar(q).split(/\s+/).filter(Boolean);
  for (const w of palabras) {
    const digitos = w.replace(/\D/g, '');
    const conds = [`nombre.ilike.%${w}%`, `apellido.ilike.%${w}%`, `documento.ilike.%${w}%`, `ci.ilike.%${w}%`];
    if (digitos.length >= 3) conds.push(`telefono_digitos.like.%${digitos.replace(/^0/, '')}%`);
    consulta = consulta.or(conds.join(','));
  }
  const { data } = await consulta.order('nombre').limit(limite);
  return (data ?? []) as PacienteMini[];
}
