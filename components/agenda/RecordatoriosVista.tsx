'use client';

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { enviarWhatsApp, mensajeWhatsApp } from '@/lib/agenda/acciones';
import { db } from '@/lib/agenda/db';
import { cargarCatalogo, cargarTurnos, type Catalogo } from '@/lib/agenda/datos';
import { nombrePaciente } from '@/lib/agenda/formato';
import { fechaLarga, fechaPY, horaPY, rangoDia, sumarDias } from '@/lib/agenda/tiempo';
import type { Turno } from '@/lib/agenda/tipos';
import { telefonoInternacional } from '@/lib/agenda/whatsapp';
import { useSesion } from './SesionContext';
import { BadgeEstado, Cargando, Segmentado, Titulo } from './ui';
import { IconoWhatsApp } from './Iconos';

interface Log { id: string; turno_id: string; tipo: string; canal: string; estado: string; detalle: string | null; created_at: string }

export function RecordatoriosVista() {
  const sesion = useSesion();
  const hoy = fechaPY();
  const [fecha, setFecha] = useState(sumarDias(hoy, 1));
  const [filtro, setFiltro] = useState<'pendientes' | 'todos'>('pendientes');
  const [cat, setCat] = useState<Catalogo | null>(null);
  const [turnos, setTurnos] = useState<Turno[] | null>(null);
  const [logs, setLogs] = useState<Log[]>([]);
  const [vistaPrevia, setVistaPrevia] = useState<string | null>(null);

  const cargar = useCallback(async () => {
    const [c, t] = await Promise.all([cargarCatalogo(), cargarTurnos(rangoDia(fecha).desde, rangoDia(fecha).hasta)]);
    setCat(c);
    let ts = t.filter(x => x.estado === 'por_confirmar' || x.estado === 'confirmado');
    if (sesion.rol === 'profesional') ts = ts.filter(x => x.profesional_id === sesion.profesionalId);
    setTurnos(ts);
    if (ts.length) {
      const { data } = await db().from('recordatorios_log').select('*').in('turno_id', ts.map(x => x.id)).order('created_at', { ascending: false });
      setLogs((data ?? []) as Log[]);
    } else setLogs([]);
  }, [fecha, sesion]);

  useEffect(() => { cargar(); }, [cargar]);

  const prof = (id: string) => cat?.profesionales.find(p => p.id === id);
  const avisado = (t: Turno) => !!(t.recordatorio_enviado_at || t.confirmacion_enviada_at);
  const lista = (turnos ?? []).filter(t => filtro === 'todos' || !avisado(t));
  const pendientes = (turnos ?? []).filter(t => !avisado(t)).length;
  const auto = cat?.config?.recordatorio_auto;

  function enviar(tipo: 'confirmacion' | 'recordatorio', t: Turno) {
    const r = enviarWhatsApp(tipo, t, prof(t.profesional_id), cat?.config ?? null);
    if (!r.ok) { alert('Este paciente no tiene un celular válido. Corregilo en su ficha.'); return; }
    r.promesa.then(cargar);
  }

  return (
    <div>
      <Titulo titulo="Recordatorios por WhatsApp" sub={`${fechaLarga(fecha)}${fecha === sumarDias(hoy, 1) ? ' · mañana' : fecha === hoy ? ' · hoy' : ''}`} />

      <div className={`mb-4 rounded-2xl border px-4 py-3 text-[13px] ${auto ? 'border-estado-confirmado/25 bg-estado-confirmado-bg text-estado-confirmado' : 'border-oro/25 bg-oro-wash text-grafito-mid'}`}>
        {auto ? (
          <>Recordatorio automático <b>activo</b>: se envía {cat?.config?.recordatorio_horas ?? 24} h antes de cada turno
            {cat?.config?.whatsapp_phone_number_id ? ' por la API de WhatsApp Business.' : '. Falta conectar la API de WhatsApp Business: mientras tanto quedan marcados aquí para enviarlos con un toque.'}</>
        ) : (
          <>Recordatorio automático <b>desactivado</b>. Enviá los avisos con un toque desde esta lista.</>
        )}
        {sesion.rol === 'admin' && <Link href="/configuracion?tab=clinica" className="ml-1 underline">Configurar</Link>}
      </div>

      <div className="mb-4 flex flex-wrap items-center gap-2">
        <div className="flex gap-1.5">
          {[[hoy, 'Hoy'], [sumarDias(hoy, 1), 'Mañana'], [sumarDias(hoy, 2), 'Pasado mañana']].map(([f, l]) => (
            <button key={f} onClick={() => setFecha(f)} className={`rounded-full border px-3 py-1.5 text-[12.5px] ${fecha === f ? 'border-grafito bg-grafito text-white' : 'border-linea-fuerte bg-white text-grafito-mid'}`}>{l}</button>
          ))}
        </div>
        <input type="date" className="campo w-auto py-1.5" value={fecha} onChange={e => e.target.value && setFecha(e.target.value)} />
        <Segmentado className="w-full sm:ml-auto sm:w-64" opciones={[{ valor: 'pendientes', label: `Sin aviso (${pendientes})` }, { valor: 'todos', label: 'Todos' }]} valor={filtro} onCambio={setFiltro} />
      </div>

      {!turnos ? <Cargando /> : lista.length === 0 ? (
        <div className="tarjeta px-6 py-10 text-center text-[13px] text-grafito-soft">
          {turnos.length ? 'Todos los pacientes de este día ya fueron avisados. ✓' : 'No hay turnos activos este día.'}
        </div>
      ) : (
        <div className="tarjeta overflow-hidden">
          <ul className="divide-y divide-linea">
            {lista.map(t => {
              const p = prof(t.profesional_id);
              const ultimo = logs.find(l => l.turno_id === t.id);
              const tel = telefonoInternacional(t.pacientes?.telefono);
              return (
                <li key={t.id} className="px-4 py-3.5">
                  <div className="flex items-start gap-3">
                    <span className="w-11 shrink-0 pt-0.5 font-mono text-[13px] text-grafito-mid">{horaPY(t.inicio)}</span>
                    <div className="min-w-0 flex-1">
                      <div className="flex flex-wrap items-center gap-2">
                        <span className="text-[14px] font-medium text-grafito-deep">{nombrePaciente(t.pacientes)}</span>
                        <BadgeEstado estado={t.estado} pequeno />
                      </div>
                      <p className="text-[12px] text-grafito-soft">
                        {p?.nombre} · {tel ? t.pacientes?.telefono : <span className="text-estado-cancelado">sin celular válido</span>}
                      </p>
                      {ultimo && (
                        <p className="mt-0.5 text-[11.5px] text-grafito-soft">
                          Último: {ultimo.tipo === 'confirmacion' ? 'confirmación' : 'recordatorio'} {ultimo.canal} · {ultimo.estado === 'enviado' ? 'enviado' : ultimo.estado === 'error' ? `error${ultimo.detalle ? ` (${ultimo.detalle})` : ''}` : 'pendiente de envío manual'} · {horaPY(ultimo.created_at)} {fechaPY(new Date(ultimo.created_at)).split('-').reverse().slice(0, 2).join('/')}
                        </p>
                      )}
                    </div>
                  </div>
                  <div className="mt-2.5 grid grid-cols-[1fr_1fr_auto] gap-2 sm:pl-14">
                    <button disabled={!tel} onClick={() => enviar('confirmacion', t)} className="btn-wa py-2 text-[12.5px]">
                      <IconoWhatsApp className="hidden h-4 w-4 sm:block" /> Confirmación {t.confirmacion_enviada_at ? '✓' : ''}
                    </button>
                    <button disabled={!tel} onClick={() => enviar('recordatorio', t)} className="btn border border-[#1F9D57]/40 bg-white py-2 text-[12.5px] text-[#1F7A47]">
                      Recordatorio {t.recordatorio_enviado_at ? '✓' : ''}
                    </button>
                    <button onClick={() => setVistaPrevia(mensajeWhatsApp('recordatorio', t, p, cat?.config ?? null))} className="btn-borde px-3 py-2 text-[12px]">Ver</button>
                  </div>
                </li>
              );
            })}
          </ul>
        </div>
      )}

      {vistaPrevia && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-grafito-deep/40 md:items-center" onClick={() => setVistaPrevia(null)}>
          <div className="pb-safe w-full max-w-md rounded-t-3xl bg-[#ECE5DD] p-5 md:rounded-3xl" onClick={e => e.stopPropagation()}>
            <p className="mb-2 text-[11px] uppercase tracking-wider text-grafito-soft">Vista previa del mensaje</p>
            <div className="rounded-2xl rounded-tr-sm bg-[#DCF8C6] px-3.5 py-2.5 text-[14px] leading-snug text-grafito-deep shadow-sm">{vistaPrevia}</div>
            <button onClick={() => setVistaPrevia(null)} className="btn-primario mt-4 w-full">Cerrar</button>
          </div>
        </div>
      )}
    </div>
  );
}
