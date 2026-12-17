'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import { useRouter, useSearchParams } from 'next/navigation';
import { db } from '@/lib/agenda/db';
import { cargarCatalogo, cargarJornadas, cargarTurnos, type Catalogo } from '@/lib/agenda/datos';
import { nombrePaciente } from '@/lib/agenda/formato';
import { bloquesDelDia, generarSlots, profesionalesDelDia, textoHorario, type Slot } from '@/lib/agenda/slots';
import { DIAS_CORTOS, fechaLarga, fechaPY, horaPY, lunesDe, rangoDia, sumarDias } from '@/lib/agenda/tiempo';
import type { Jornada, PacienteMini, Profesional, Turno } from '@/lib/agenda/tipos';
import { useSesion } from './SesionContext';
import { DetalleTurno } from './DetalleTurno';
import { NuevoTurno } from './NuevoTurno';
import { BadgeEstado, Cargando, Leyenda, Modal } from './ui';
import { IconoDer, IconoIzq } from './Iconos';

type Seleccion =
  | { tipo: 'nuevo'; profesional: Profesional; slot: Slot }
  | { tipo: 'detalle'; turnoId: string }
  | null;

export function AgendaVista() {
  const sesion = useSesion();
  const router = useRouter();
  const params = useSearchParams();
  const hoy = fechaPY();
  const fecha = params.get('fecha') && /^\d{4}-\d{2}-\d{2}$/.test(params.get('fecha')!) ? params.get('fecha')! : hoy;
  const lunes = lunesDe(fecha);
  const semana = Array.from({ length: 7 }, (_, i) => sumarDias(lunes, i));

  const [cat, setCat] = useState<Catalogo | null>(null);
  const [jornadas, setJornadas] = useState<Jornada[]>([]);
  const [turnosSemana, setTurnosSemana] = useState<Turno[]>([]);
  const [filtro, setFiltro] = useState<string>('todos');
  const [sel, setSel] = useState<Seleccion>(null);
  const [pacienteIni, setPacienteIni] = useState<PacienteMini | null>(null);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);

  // paciente preseleccionado desde la ficha (?paciente=id)
  useEffect(() => {
    const pid = params.get('paciente');
    if (!pid) return;
    db().from('pacientes').select('id, nombre, apellido, documento, telefono').eq('id', pid).maybeSingle()
      .then(({ data }) => setPacienteIni((data as PacienteMini) ?? null));
  }, [params]);

  useEffect(() => {
    try { const f = localStorage.getItem('agenda.filtro'); if (f) setFiltro(f); } catch {}
  }, []);

  const cargar = useCallback(async () => {
    try {
      const [c, j, t] = await Promise.all([
        cargarCatalogo(),
        cargarJornadas(lunes, sumarDias(lunes, 6)),
        cargarTurnos(rangoDia(lunes).desde, rangoDia(sumarDias(lunes, 6)).hasta),
      ]);
      setCat(c); setJornadas(j); setTurnosSemana(t); setError(null);
    } catch (e: any) {
      setError(e?.message ?? 'No se pudo cargar la agenda.');
    } finally {
      setCargando(false);
    }
  }, [lunes]);

  useEffect(() => { setCargando(true); cargar(); }, [cargar]);

  // tiempo real: si secretaría o un profesional cambia algo, se actualiza sola
  useEffect(() => {
    const canal = db().channel('agenda-turnos')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'turnos' }, () => cargar())
      .on('postgres_changes', { event: '*', schema: 'public', table: 'pagos' }, () => cargar())
      .subscribe();
    const foco = () => document.visibilityState === 'visible' && cargar();
    document.addEventListener('visibilitychange', foco);
    const intervalo = setInterval(cargar, 60_000);
    return () => { db().removeChannel(canal); document.removeEventListener('visibilitychange', foco); clearInterval(intervalo); };
  }, [cargar]);

  const turnosDia = useMemo(() => turnosSemana.filter(t => fechaPY(new Date(t.inicio)) === fecha), [turnosSemana, fecha]);

  const profesDia = useMemo(() => {
    if (!cat) return [];
    let ps = profesionalesDelDia(fecha, cat.profesionales, cat.horarios, jornadas, turnosDia);
    if (sesion.rol === 'profesional') ps = ps.filter(p => p.id === sesion.profesionalId);
    return ps;
  }, [cat, fecha, jornadas, turnosDia, sesion]);

  const visibles = filtro === 'todos' ? profesDia : profesDia.filter(p => p.id === filtro);
  const intervalo = cat?.config?.intervalo_min ?? 30;

  function irA(f: string) {
    const q = new URLSearchParams(params.toString());
    q.set('fecha', f);
    router.replace(`/agenda?${q.toString()}`, { scroll: false });
  }
  function elegirFiltro(f: string) {
    setFiltro(f);
    try { localStorage.setItem('agenda.filtro', f); } catch {}
  }
  function alCrear() {
    setSel(null);
    if (pacienteIni) {
      setPacienteIni(null);
      const q = new URLSearchParams(params.toString()); q.delete('paciente');
      router.replace(`/agenda?${q.toString()}`, { scroll: false });
    }
    cargar();
  }

  const turnoSel = sel?.tipo === 'detalle' ? turnosSemana.find(t => t.id === sel.turnoId) : undefined;

  return (
    <div>
      <div className="mb-3 flex flex-wrap items-end justify-between gap-2">
        <div>
          <h1 className="font-serif text-[30px] font-medium leading-tight text-grafito-deep md:text-[36px]">Agenda</h1>
          <p className="text-[13px] text-grafito-soft">{fechaLarga(fecha)}{fecha === hoy ? ' · Hoy' : ''}</p>
        </div>
        {fecha !== hoy && <button onClick={() => irA(hoy)} className="btn-borde py-2 text-[12.5px]">Ir a hoy</button>}
      </div>

      {pacienteIni && (
        <div className="mb-3 rounded-xl border border-oro/30 bg-oro-wash px-3.5 py-2.5 text-[13px] text-grafito-mid">
          Elegí un horario libre para <b className="text-grafito-deep">{nombrePaciente(pacienteIni)}</b>.{' '}
          <button className="underline" onClick={() => { setPacienteIni(null); const q = new URLSearchParams(params.toString()); q.delete('paciente'); router.replace(`/agenda?${q}`); }}>Quitar</button>
        </div>
      )}

      {/* ------- semana con botones por día ------- */}
      <div className="tarjeta mb-3 flex items-center gap-1 p-1.5">
        <button onClick={() => irA(sumarDias(lunes, -7))} className="shrink-0 rounded-lg p-1 text-grafito-soft hover:bg-crema md:p-2" aria-label="Semana anterior"><IconoIzq /></button>
        <div className="flex min-w-0 flex-1 gap-0.5 md:gap-1">
          {semana.map((d, i) => {
            const n = turnosSemana.filter(t => t.estado !== 'cancelado' && fechaPY(new Date(t.inicio)) === d).length;
            const act = d === fecha;
            return (
              <button key={d} onClick={() => irA(d)}
                className={`flex min-w-0 flex-1 flex-col items-center rounded-xl px-0.5 py-2 transition ${act ? 'bg-grafito text-white' : d === hoy ? 'bg-oro-wash text-grafito-deep' : 'text-grafito-mid hover:bg-crema'}`}>
                <span className={`text-[10.5px] uppercase tracking-wide ${act ? 'text-white/70' : 'text-grafito-soft'}`}>{DIAS_CORTOS[i]}</span>
                <span className="text-[17px] font-medium leading-tight">{Number(d.slice(8))}</span>
                <span className={`mt-0.5 h-4 text-[10px] ${act ? 'text-oro-claro' : 'text-oro'}`}>{n > 0 ? n : ''}</span>
              </button>
            );
          })}
        </div>
        <button onClick={() => irA(sumarDias(lunes, 7))} className="shrink-0 rounded-lg p-1 text-grafito-soft hover:bg-crema md:p-2" aria-label="Semana siguiente"><IconoDer /></button>
      </div>

      {/* ------- filtro por profesional ------- */}
      {sesion.rol !== 'profesional' && profesDia.length > 1 && (
        <div className="scroll-x -mx-4 mb-3 flex gap-1.5 px-4 md:mx-0 md:px-0">
          {[{ id: 'todos', nombre: `Todos (${profesDia.length})`, color: '' }, ...profesDia].map(p => (
            <button key={p.id} onClick={() => elegirFiltro(p.id)}
              className={`flex shrink-0 items-center gap-1.5 rounded-full border px-3 py-1.5 text-[12.5px] ${filtro === p.id ? 'border-grafito bg-grafito text-white' : 'border-linea-fuerte bg-white text-grafito-mid'}`}>
              {p.color && <span className="h-2 w-2 rounded-full" style={{ background: p.color }} />}
              {p.nombre}
            </button>
          ))}
        </div>
      )}

      <div className="mb-4 hidden md:block"><Leyenda /></div>

      {error && <p className="mb-3 rounded-xl bg-estado-cancelado-bg px-4 py-3 text-[13px] text-estado-cancelado">{error}</p>}
      {cargando && !cat ? <Cargando /> : visibles.length === 0 ? (
        <div className="tarjeta px-6 py-12 text-center">
          <p className="font-serif text-[22px] text-grafito-deep">Sin atención este día</p>
          <p className="mt-1 text-[13px] text-grafito-soft">
            {sesion.rol === 'profesional' && !sesion.profesionalId
              ? 'Tu usuario todavía no está vinculado a un profesional. Pedíselo al administrador.'
              : 'Ningún profesional tiene horario cargado. Podés agregar una jornada especial en Configuración.'}
          </p>
        </div>
      ) : (
        <div className={`grid gap-3.5 ${visibles.length > 1 ? 'md:grid-flow-col md:auto-cols-[minmax(270px,1fr)] md:overflow-x-auto md:pb-2' : 'md:max-w-xl'}`}>
          {visibles.map(p => (
            <ColumnaProfesional
              key={p.id} profesional={p} fecha={fecha} intervalo={intervalo}
              bloques={bloquesDelDia(p.id, fecha, cat!.horarios, jornadas)}
              turnos={turnosDia.filter(t => t.profesional_id === p.id)}
              onLibre={slot => setSel({ tipo: 'nuevo', profesional: p, slot })}
              onTurno={t => setSel({ tipo: 'detalle', turnoId: t.id })}
            />
          ))}
        </div>
      )}

      <div className="mt-4 md:hidden"><Leyenda /></div>

      <Modal abierto={sel?.tipo === 'nuevo'} onCerrar={() => setSel(null)} titulo="Nuevo turno">
        {sel?.tipo === 'nuevo' && cat && (
          <NuevoTurno
            fecha={fecha} hora={sel.slot.hora} inicioISO={sel.slot.inicio} profesional={sel.profesional}
            servicios={cat.servicios} pacienteInicial={pacienteIni} onCreado={alCrear} onCancelar={() => setSel(null)}
          />
        )}
      </Modal>
      <Modal abierto={!!turnoSel} onCerrar={() => setSel(null)} titulo="Turno" subtitulo={turnoSel ? `${horaPY(turnoSel.inicio)} · ${cat?.profesionales.find(p => p.id === turnoSel.profesional_id)?.nombre ?? ''}` : undefined}>
        {turnoSel && (
          <DetalleTurno
            turno={turnoSel} profesional={cat?.profesionales.find(p => p.id === turnoSel.profesional_id)}
            config={cat?.config ?? null} onCambio={cargar} onCerrar={() => setSel(null)}
          />
        )}
      </Modal>
    </div>
  );
}

function ColumnaProfesional({
  profesional, fecha, intervalo, bloques, turnos, onLibre, onTurno,
}: {
  profesional: Profesional; fecha: string; intervalo: number; bloques: ReturnType<typeof bloquesDelDia>;
  turnos: Turno[]; onLibre: (s: Slot) => void; onTurno: (t: Turno) => void;
}) {
  const slots = generarSlots(fecha, bloques, turnos, intervalo);
  const cancelados = turnos.filter(t => t.estado === 'cancelado');
  const activos = turnos.filter(t => t.estado !== 'cancelado');
  const libres = slots.filter(s => s.estado === 'libre').length;
  const ahora = Date.now();
  const jornada = bloques.find(b => b.origen === 'jornada');

  return (
    <section className="tarjeta overflow-hidden">
      <header className="border-b border-linea px-4 py-3" style={{ boxShadow: `inset 4px 0 0 ${profesional.color}` }}>
        <p className="text-[15px] font-medium text-grafito-deep">{profesional.nombre}</p>
        <p className="text-[12px] text-grafito-soft">{profesional.especialidad}</p>
        <div className="mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1 text-[11.5px] text-grafito-mid">
          <span>{textoHorario(bloques) || 'Fuera de horario'}</span>
          <span className="text-grafito-soft">{activos.length} turnos · {libres} libres</span>
          {jornada && <span className="rounded-full bg-oro-wash px-2 py-0.5 text-[10.5px] text-oro">Jornada especial{jornada.nota ? ` · ${jornada.nota}` : ''}</span>}
        </div>
      </header>
      <ul className="divide-y divide-linea">
        {slots.map(s => {
          const pasado = new Date(s.inicio).getTime() + intervalo * 60000 < ahora;
          if (s.estado === 'libre') {
            return (
              <li key={s.inicio}>
                <button onClick={() => onLibre(s)} className={`group flex w-full items-center gap-3 px-4 py-2.5 text-left hover:bg-crema active:bg-crema ${pasado ? 'opacity-45' : ''}`}>
                  <span className="w-11 shrink-0 font-mono text-[12.5px] text-grafito-mid">{s.hora}</span>
                  <span className="flex-1 rounded-lg border border-dashed border-linea-fuerte px-3 py-1.5 text-[12.5px] text-grafito-soft group-hover:border-oro group-hover:text-oro">
                    Libre <span className="float-right text-[15px] leading-none">+</span>
                  </span>
                </button>
              </li>
            );
          }
          const t = s.turno!;
          return (
            <li key={s.inicio + t.id}>
              <button onClick={() => onTurno(t)} className="flex w-full items-center gap-3 px-4 py-2.5 text-left hover:bg-crema active:bg-crema">
                <span className="w-11 shrink-0 font-mono text-[12.5px] text-grafito-mid">{s.hora}</span>
                {s.continuacion ? (
                  <span className="flex-1 truncate border-l-2 border-linea-fuerte pl-3 text-[12px] text-grafito-soft">↳ continúa {nombrePaciente(t.pacientes)}</span>
                ) : (
                  <span className="flex min-w-0 flex-1 items-center gap-2">
                    <span className="min-w-0 flex-1">
                      <span className={`block truncate text-[13.5px] ${t.estado === 'ausente' ? 'text-grafito-soft' : 'font-medium text-grafito-deep'}`}>
                        {nombrePaciente(t.pacientes)}
                      </span>
                      <span className="block truncate text-[11.5px] text-grafito-soft">
                        {s.extra ? 'Sobreturno · ' : ''}{t.motivo || (t.pacientes?.telefono ?? '')}
                      </span>
                    </span>
                    <BadgeEstado estado={t.estado} pequeno />
                  </span>
                )}
              </button>
            </li>
          );
        })}
        {slots.length === 0 && <li className="px-4 py-6 text-center text-[12.5px] text-grafito-soft">Sin horarios este día.</li>}
      </ul>
      {cancelados.length > 0 && (
        <details className="border-t border-linea px-4 py-2.5 text-[12px] text-grafito-soft">
          <summary className="cursor-pointer">Cancelados ({cancelados.length})</summary>
          <ul className="mt-1.5 space-y-1">
            {cancelados.map(t => (
              <li key={t.id}>
                <button onClick={() => onTurno(t)} className="line-through hover:text-grafito">{horaPY(t.inicio)} · {nombrePaciente(t.pacientes)}</button>
              </li>
            ))}
          </ul>
        </details>
      )}
    </section>
  );
}
