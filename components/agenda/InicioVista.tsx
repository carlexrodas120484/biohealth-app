'use client';

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { db } from '@/lib/agenda/db';
import { enviarWhatsApp } from '@/lib/agenda/acciones';
import { cargarCatalogo, cargarJornadas, cargarTurnos, type Catalogo } from '@/lib/agenda/datos';
import { gs, nombrePaciente } from '@/lib/agenda/formato';
import { bloquesDelDia, profesionalesDelDia, textoHorario } from '@/lib/agenda/slots';
import { fechaLarga, fechaPY, horaPY, rangoDia, sumarDias } from '@/lib/agenda/tiempo';
import type { Jornada, Turno } from '@/lib/agenda/tipos';
import { useSesion } from './SesionContext';
import { DetalleTurno } from './DetalleTurno';
import { BadgeEstado, Cargando, Metrica, Modal } from './ui';
import { IconoWhatsApp } from './Iconos';

interface Resumen { turnos: number; confirmados: number; en_espera?: number; atendidos: number; pendientes: number; ausentes: number; cancelados: number; cobrado: number; senas: number }

function saludo() {
  const h = Number(new Intl.DateTimeFormat('en-GB', { timeZone: 'America/Asuncion', hour: 'numeric', hourCycle: 'h23' }).format(new Date()));
  return h < 12 ? 'Buenos días' : h < 19 ? 'Buenas tardes' : 'Buenas noches';
}

export function InicioVista() {
  const sesion = useSesion();
  const hoy = fechaPY();
  const manana = sumarDias(hoy, 1);
  const [cat, setCat] = useState<Catalogo | null>(null);
  const [res, setRes] = useState<Resumen | null>(null);
  const [turnos, setTurnos] = useState<Turno[]>([]);
  const [turnosManana, setTurnosManana] = useState<Turno[]>([]);
  const [jornadas, setJornadas] = useState<Jornada[]>([]);
  const [selId, setSelId] = useState<string | null>(null);

  const cargar = useCallback(async () => {
    const [c, r, t, tm, j] = await Promise.all([
      cargarCatalogo(),
      db().rpc('fn_resumen_dia', { p_fecha: hoy }),
      cargarTurnos(rangoDia(hoy).desde, rangoDia(hoy).hasta),
      cargarTurnos(rangoDia(manana).desde, rangoDia(manana).hasta),
      cargarJornadas(hoy, hoy),
    ]);
    setCat(c); setRes(r.data as Resumen); setTurnos(t); setTurnosManana(tm); setJornadas(j);
  }, [hoy, manana]);

  useEffect(() => {
    cargar();
    const canal = db().channel('inicio')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'turnos' }, () => cargar())
      .on('postgres_changes', { event: '*', schema: 'public', table: 'pagos' }, () => cargar())
      .subscribe();
    const i = setInterval(cargar, 60_000);
    return () => { db().removeChannel(canal); clearInterval(i); };
  }, [cargar]);

  const profesHoy = useMemo(
    () => (cat ? profesionalesDelDia(hoy, cat.profesionales, cat.horarios, jornadas, turnos) : [])
      .filter(p => sesion.rol !== 'profesional' || p.id === sesion.profesionalId),
    [cat, hoy, jornadas, turnos, sesion],
  );
  const activos = turnos.filter(t => t.estado !== 'cancelado');
  const ahora = Date.now();
  const proximos = activos.filter(t => new Date(t.fin).getTime() >= ahora && t.estado !== 'atendido' && t.estado !== 'ausente');
  const pendientesRecordatorio = turnosManana.filter(t => (t.estado === 'por_confirmar' || t.estado === 'confirmado') && !t.recordatorio_enviado_at && !t.confirmacion_enviada_at).length;
  const prof = (id: string) => cat?.profesionales.find(p => p.id === id);
  const sel = turnos.find(t => t.id === selId);

  if (!res || !cat) return <Cargando />;

  return (
    <div className="space-y-5 md:space-y-6">
      <div>
        <p className="sobretitulo">{fechaLarga(hoy)}</p>
        <h1 className="mt-1 font-serif text-[30px] font-medium leading-tight text-grafito-deep md:text-[38px]">
          {saludo()}, {sesion.nombre.split(' ')[0]}
        </h1>
      </div>

      <div className="grid grid-cols-2 gap-2.5 md:grid-cols-5 md:gap-3.5">
        <Metrica titulo="Turnos del día" valor={res.turnos} detalle={res.cancelados ? `${res.cancelados} cancelados` : undefined} />
        <Metrica titulo="Confirmados" valor={res.confirmados} detalle={res.en_espera ? `${res.en_espera} en sala de espera` : undefined} />
        <Metrica titulo="Atendidos" valor={res.atendidos} detalle={res.ausentes ? `${res.ausentes} ausentes` : undefined} />
        <Metrica titulo="Por confirmar" valor={res.pendientes} />
        {sesion.rol !== 'profesional' ? (
          <div className="col-span-2 md:col-span-1">
            <Metrica titulo="Cobrado hoy" valor={<span className="text-[24px] md:text-[26px]">{gs(res.cobrado)}</span>} detalle={res.senas ? `incluye ${gs(res.senas)} en señas` : undefined} destacado />
          </div>
        ) : (
          <div className="col-span-2 md:col-span-1">
            <Metrica titulo="Mis cobros de hoy" valor={<span className="text-[24px] md:text-[26px]">{gs(res.cobrado)}</span>} destacado />
          </div>
        )}
      </div>

      <div className="grid gap-5 md:grid-cols-[1.6fr_1fr]">
        <section className="tarjeta">
          <div className="flex items-center justify-between border-b border-linea px-4 py-3.5">
            <p className="sobretitulo">Próximos turnos de hoy</p>
            <Link href="/agenda" className="text-[12.5px] text-grafito-mid hover:text-oro">Ver agenda →</Link>
          </div>
          {proximos.length === 0 ? (
            <p className="px-4 py-10 text-center text-[13px] text-grafito-soft">
              {activos.length ? 'No quedan turnos pendientes hoy.' : 'No hay turnos agendados para hoy.'}
            </p>
          ) : (
            <ul className="divide-y divide-linea">
              {proximos.map(t => {
                const p = prof(t.profesional_id);
                return (
                  <li key={t.id} className="flex items-center gap-3 px-4 py-3">
                    <button onClick={() => setSelId(t.id)} className="flex min-w-0 flex-1 items-center gap-3 text-left">
                      <span className="w-11 shrink-0 font-mono text-[13px] text-grafito-mid">{horaPY(t.inicio)}</span>
                      <span className="h-8 w-1 shrink-0 rounded-full" style={{ background: p?.color }} />
                      <span className="min-w-0 flex-1">
                        <span className="block truncate text-[14px] font-medium text-grafito-deep">{nombrePaciente(t.pacientes)}</span>
                        <span className="block truncate text-[11.5px] text-grafito-soft">{p?.nombre}</span>
                      </span>
                      <BadgeEstado estado={t.estado} pequeno />
                    </button>
                    {t.estado === 'por_confirmar' && t.pacientes?.telefono && (
                      <button onClick={() => enviarWhatsApp('confirmacion', t, p, cat.config).promesa.then(cargar)} className="rounded-full bg-[#1F9D57] p-2 text-white" aria-label="Confirmar por WhatsApp">
                        <IconoWhatsApp className="h-4 w-4" />
                      </button>
                    )}
                  </li>
                );
              })}
            </ul>
          )}
        </section>

        <div className="space-y-5">
          <section className="tarjeta">
            <p className="sobretitulo border-b border-linea px-4 py-3.5">Atienden hoy</p>
            {profesHoy.length === 0 ? (
              <p className="px-4 py-6 text-center text-[13px] text-grafito-soft">Nadie tiene horario hoy.</p>
            ) : (
              <ul className="divide-y divide-linea">
                {profesHoy.map(p => {
                  const n = activos.filter(t => t.profesional_id === p.id).length;
                  return (
                    <li key={p.id}>
                      <Link href={`/agenda?fecha=${hoy}`} onClick={() => { try { localStorage.setItem('agenda.filtro', p.id); } catch {} }} className="flex items-center gap-3 px-4 py-3 hover:bg-crema">
                        <span className="h-2.5 w-2.5 rounded-full" style={{ background: p.color }} />
                        <span className="min-w-0 flex-1">
                          <span className="block truncate text-[13.5px] text-grafito-deep">{p.nombre}</span>
                          <span className="block text-[11.5px] text-grafito-soft">{textoHorario(bloquesDelDia(p.id, hoy, cat.horarios, jornadas))}</span>
                        </span>
                        <span className="text-[12px] text-grafito-mid">{n} {n === 1 ? 'turno' : 'turnos'}</span>
                      </Link>
                    </li>
                  );
                })}
              </ul>
            )}
          </section>

          <Link href="/recordatorios" className="tarjeta flex items-center gap-3 p-4 hover:border-oro/40">
            <span className="rounded-full bg-[#1F9D57]/10 p-2.5 text-[#1F7A47]"><IconoWhatsApp /></span>
            <span className="flex-1">
              <span className="block text-[14px] font-medium text-grafito-deep">Recordatorios de mañana</span>
              <span className="block text-[12px] text-grafito-soft">
                {pendientesRecordatorio ? `${pendientesRecordatorio} pacientes sin aviso` : `${turnosManana.filter(t => t.estado !== 'cancelado').length} turnos · todos avisados`}
                {cat.config?.recordatorio_auto ? ' · automático activo' : ''}
              </span>
            </span>
            <span className="text-grafito-soft">→</span>
          </Link>

          <div className="grid grid-cols-2 gap-2.5">
            <Link href="/agenda" className="btn-primario py-3">Nuevo turno</Link>
            {sesion.rol !== 'profesional' && <Link href="/cobros" className="btn-borde py-3">Registrar cobro</Link>}
          </div>
        </div>
      </div>

      <Modal abierto={!!sel} onCerrar={() => setSelId(null)} titulo="Turno" subtitulo={sel ? `${horaPY(sel.inicio)} · ${prof(sel.profesional_id)?.nombre}` : ''}>
        {sel && <DetalleTurno turno={sel} profesional={prof(sel.profesional_id)} config={cat.config} onCambio={cargar} onCerrar={() => setSelId(null)} />}
      </Modal>
    </div>
  );
}
