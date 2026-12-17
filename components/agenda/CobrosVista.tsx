'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import { db, SELECT_TURNO } from '@/lib/agenda/db';
import { registrarPago } from '@/lib/agenda/acciones';
import { cargarCatalogo, type Catalogo } from '@/lib/agenda/datos';
import { gs, leerGs, mensajeError, METODOS, nombrePaciente } from '@/lib/agenda/formato';
import { fechaCorta, fechaPY, horaPY, lunesDe, rangoDia, sumarDias } from '@/lib/agenda/tiempo';
import { saldoTurno, type MetodoPago, type PacienteMini, type Pago, type Turno } from '@/lib/agenda/tipos';
import { BuscadorPaciente } from './BuscadorPaciente';
import { useSesion } from './SesionContext';
import { Aviso, Cargando, Metrica, Modal, Segmentado, Titulo } from './ui';

type PagoFila = Pago & { pacientes: PacienteMini | null };
type Periodo = 'hoy' | 'ayer' | 'semana' | 'mes' | 'otro';

function rangoPeriodo(p: Periodo, desde: string, hasta: string): [string, string] {
  const hoy = fechaPY();
  if (p === 'hoy') return [hoy, hoy];
  if (p === 'ayer') return [sumarDias(hoy, -1), sumarDias(hoy, -1)];
  if (p === 'semana') return [lunesDe(hoy), hoy];
  if (p === 'mes') return [hoy.slice(0, 8) + '01', hoy];
  return [desde, hasta];
}

export function CobrosVista() {
  const sesion = useSesion();
  const staff = sesion.rol !== 'profesional';
  const [cat, setCat] = useState<Catalogo | null>(null);
  const [vista, setVista] = useState<'cobros' | 'saldos' | 'caja'>('cobros');
  const [periodo, setPeriodo] = useState<Periodo>('hoy');
  const [desde, setDesde] = useState(fechaPY());
  const [hasta, setHasta] = useState(fechaPY());
  const [profFiltro, setProfFiltro] = useState('');
  const [pagos, setPagos] = useState<PagoFila[] | null>(null);
  const [saldos, setSaldos] = useState<Turno[] | null>(null);
  const [nuevo, setNuevo] = useState(false);
  const [anular, setAnular] = useState<PagoFila | null>(null);

  const [d, h] = rangoPeriodo(periodo, desde, hasta);

  const cargar = useCallback(async () => {
    const c = await cargarCatalogo();
    setCat(c);
    let q = db().from('pagos').select('*, pacientes(id, nombre, apellido, documento, telefono)')
      .gte('fecha', rangoDia(d).desde).lt('fecha', rangoDia(h).hasta).order('fecha', { ascending: false });
    if (profFiltro) q = q.eq('profesional_id', profFiltro);
    const { data } = await q;
    setPagos((data ?? []) as PagoFila[]);
  }, [d, h, profFiltro]);

  const cargarSaldos = useCallback(async () => {
    const { data } = await db().from('turnos').select(SELECT_TURNO)
      .eq('estado', 'atendido').gte('inicio', rangoDia(sumarDias(fechaPY(), -90)).desde).order('inicio', { ascending: false });
    setSaldos(((data ?? []) as unknown as Turno[]).filter(t => saldoTurno(t).saldo > 0));
  }, []);

  useEffect(() => { cargar(); }, [cargar]);
  useEffect(() => { if (vista === 'saldos') cargarSaldos(); }, [vista, cargarSaldos]);

  const validos = useMemo(() => (pagos ?? []).filter(p => !p.anulado), [pagos]);
  const total = validos.reduce((s, p) => s + Number(p.monto), 0);
  const porMetodo = (m: MetodoPago) => validos.filter(p => p.metodo === m).reduce((s, p) => s + Number(p.monto), 0);
  const senas = validos.filter(p => p.tipo === 'sena').reduce((s, p) => s + Number(p.monto), 0);
  const prof = (id: string) => cat?.profesionales.find(p => p.id === id);

  return (
    <div>
      <Titulo
        titulo="Cobros"
        sub={d === h ? fechaCorta(d) : `${fechaCorta(d)} al ${fechaCorta(h)}`}
        acciones={staff ? <button onClick={() => setNuevo(true)} className="btn-primario">+ Registrar cobro</button> : undefined}
      />

      {staff && (
        <Segmentado className="mb-4 max-w-md" opciones={[{ valor: 'cobros', label: 'Cobros' }, { valor: 'saldos', label: 'Saldos' }, { valor: 'caja', label: 'Cierre de caja' }]} valor={vista} onCambio={setVista} />
      )}

      {vista === 'caja' ? <CierreCaja onCambio={cargar} /> : vista === 'cobros' ? (
        <>
          <div className="mb-4 flex flex-wrap items-center gap-2">
            <div className="scroll-x flex gap-1.5">
              {([['hoy', 'Hoy'], ['ayer', 'Ayer'], ['semana', 'Esta semana'], ['mes', 'Este mes'], ['otro', 'Elegir fechas']] as [Periodo, string][]).map(([v, l]) => (
                <button key={v} onClick={() => setPeriodo(v)} className={`shrink-0 rounded-full border px-3 py-1.5 text-[12.5px] ${periodo === v ? 'border-grafito bg-grafito text-white' : 'border-linea-fuerte bg-white text-grafito-mid'}`}>{l}</button>
              ))}
            </div>
            {periodo === 'otro' && (
              <div className="flex items-center gap-1.5">
                <input type="date" className="campo w-auto py-1.5" value={desde} onChange={e => setDesde(e.target.value)} />
                <span className="text-grafito-soft">a</span>
                <input type="date" className="campo w-auto py-1.5" value={hasta} onChange={e => setHasta(e.target.value)} />
              </div>
            )}
            {staff && cat && (
              <select className="campo w-auto py-1.5 md:ml-auto" value={profFiltro} onChange={e => setProfFiltro(e.target.value)}>
                <option value="">Todos los profesionales</option>
                {cat.profesionales.map(p => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            )}
          </div>

          <div className="mb-5 grid grid-cols-2 gap-2.5 md:grid-cols-6 md:gap-3">
            <div className="col-span-2"><Metrica titulo="Total cobrado" valor={<span className="text-[26px]">{gs(total)}</span>} detalle={`${validos.length} cobros${senas ? ` · señas ${gs(senas)}` : ''}`} destacado /></div>
            {(Object.keys(METODOS) as MetodoPago[]).map(m => (
              <Metrica key={m} titulo={METODOS[m]} valor={<span className="text-[19px] md:text-[20px]">{gs(porMetodo(m))}</span>} />
            ))}
          </div>

          {!pagos ? <Cargando /> : pagos.length === 0 ? (
            <div className="tarjeta px-6 py-10 text-center text-[13px] text-grafito-soft">No hay cobros en este período.</div>
          ) : (
            <div className="tarjeta overflow-hidden">
              <ul className="divide-y divide-linea">
                {pagos.map(p => (
                  <li key={p.id} className={`flex items-center gap-3 px-4 py-3 ${p.anulado ? 'opacity-50' : ''}`}>
                    <span className="w-[72px] shrink-0 text-[12px] text-grafito-mid">
                      {fechaCorta(fechaPY(new Date(p.fecha))).slice(0, 5)}<br /><span className="font-mono text-grafito-soft">{horaPY(p.fecha)}</span>
                    </span>
                    <span className="min-w-0 flex-1">
                      <span className={`block truncate text-[13.5px] text-grafito-deep ${p.anulado ? 'line-through' : ''}`}>{nombrePaciente(p.pacientes)}</span>
                      <span className="block truncate text-[11.5px] text-grafito-soft">
                        {prof(p.profesional_id)?.nombre} · {p.tipo === 'sena' ? 'Seña' : 'Pago'} · {METODOS[p.metodo]}{p.referencia ? ` · ${p.referencia}` : ''}
                        {p.anulado ? ` · ANULADO${p.anulado_motivo ? `: ${p.anulado_motivo}` : ''}` : ''}{p.liquidacion_id ? ' · liquidado' : ''}{p.cierre_id ? ' · caja cerrada' : ''}
                      </span>
                    </span>
                    <span className="text-right text-[14px] font-medium text-grafito-deep">{gs(p.monto)}</span>
                    {staff && !p.anulado && !p.liquidacion_id && (!p.cierre_id || sesion.rol === 'admin') && (
                      <button onClick={() => setAnular(p)} className="rounded-lg px-2 py-1 text-[11.5px] text-grafito-soft hover:bg-estado-cancelado-bg hover:text-estado-cancelado">Anular</button>
                    )}
                  </li>
                ))}
              </ul>
            </div>
          )}
        </>
      ) : (
        !saldos ? <Cargando /> : saldos.length === 0 ? (
          <div className="tarjeta px-6 py-10 text-center text-[13px] text-grafito-soft">No hay pacientes atendidos con saldo pendiente (últimos 90 días).</div>
        ) : (
          <div className="tarjeta overflow-hidden">
            <ul className="divide-y divide-linea">
              {saldos.map(t => (
                <li key={t.id} className="flex items-center gap-3 px-4 py-3">
                  <span className="w-[72px] shrink-0 text-[12px] text-grafito-mid">{fechaCorta(fechaPY(new Date(t.inicio)))}</span>
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[13.5px] text-grafito-deep">{nombrePaciente(t.pacientes)}</span>
                    <span className="block truncate text-[11.5px] text-grafito-soft">{prof(t.profesional_id)?.nombre} · precio {gs(t.precio)}</span>
                  </span>
                  <span className="text-[14px] font-medium text-estado-pendiente">{gs(saldoTurno(t).saldo)}</span>
                </li>
              ))}
            </ul>
          </div>
        )
      )}

      <Modal abierto={nuevo} onCerrar={() => setNuevo(false)} titulo="Registrar cobro">
        {nuevo && cat && <NuevoCobro cat={cat} onListo={() => { setNuevo(false); cargar(); if (vista === 'saldos') cargarSaldos(); }} />}
      </Modal>
      <Modal abierto={!!anular} onCerrar={() => setAnular(null)} titulo="Anular cobro" subtitulo={anular ? `${nombrePaciente(anular.pacientes)} · ${gs(anular.monto)}` : ''}>
        {anular && <AnularCobro pago={anular} onListo={() => { setAnular(null); cargar(); }} />}
      </Modal>
    </div>
  );
}

function AnularCobro({ pago, onListo }: { pago: Pago; onListo: () => void }) {
  const [motivo, setMotivo] = useState('');
  const [error, setError] = useState<string | null>(null);
  async function anular(e: React.FormEvent) {
    e.preventDefault();
    if (!motivo.trim()) { setError('Indicá el motivo de la anulación.'); return; }
    const { error } = await db().from('pagos').update({ anulado: true, anulado_motivo: motivo.trim() }).eq('id', pago.id);
    if (error) setError(mensajeError(error)); else onListo();
  }
  return (
    <form onSubmit={anular} className="space-y-3">
      <p className="text-[13px] text-grafito-mid">El cobro queda registrado como anulado (no se borra) y deja de sumar en caja y liquidación.</p>
      <input className="campo" placeholder="Motivo (ej. cargado por error)" value={motivo} onChange={e => setMotivo(e.target.value)} autoFocus />
      {error && <Aviso>{error}</Aviso>}
      <button className="btn w-full bg-estado-cancelado text-white">Anular cobro</button>
    </form>
  );
}

function NuevoCobro({ cat, onListo }: { cat: Catalogo; onListo: () => void }) {
  const [paciente, setPaciente] = useState<PacienteMini | null>(null);
  const [turnos, setTurnos] = useState<Turno[]>([]);
  const [turnoId, setTurnoId] = useState('');
  const [profId, setProfId] = useState(cat.profesionales[0]?.id ?? '');
  const [monto, setMonto] = useState('');
  const [metodo, setMetodo] = useState<MetodoPago>('efectivo');
  const [tipo, setTipo] = useState<'sena' | 'pago'>('pago');
  const [referencia, setReferencia] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [guardando, setGuardando] = useState(false);

  useEffect(() => {
    if (!paciente) return;
    db().from('turnos').select(SELECT_TURNO).eq('paciente_id', paciente.id).neq('estado', 'cancelado')
      .gte('inicio', rangoDia(sumarDias(fechaPY(), -60)).desde).order('inicio', { ascending: false }).limit(20)
      .then(({ data }) => {
        const ts = ((data ?? []) as unknown as Turno[]).filter(t => saldoTurno(t).saldo > 0);
        setTurnos(ts);
        if (ts[0]) { setTurnoId(ts[0].id); setMonto(String(saldoTurno(ts[0]).saldo)); setTipo(ts[0].estado === 'atendido' ? 'pago' : 'sena'); }
      });
  }, [paciente]);

  const turno = turnos.find(t => t.id === turnoId);

  async function guardar(e: React.FormEvent) {
    e.preventDefault();
    if (!paciente) { setError('Elegí el paciente.'); return; }
    const m = leerGs(monto);
    if (m <= 0) { setError('Ingresá el monto.'); return; }
    setGuardando(true);
    const { error } = await registrarPago({
      turno_id: turno?.id ?? null, paciente_id: paciente.id, profesional_id: turno?.profesional_id ?? profId,
      monto: m, metodo, tipo, referencia,
    });
    setGuardando(false);
    if (error) setError(mensajeError(error)); else onListo();
  }

  return (
    <form onSubmit={guardar} className="space-y-4">
      <div>
        <span className="etiqueta">Paciente</span>
        {paciente ? (
          <div className="flex items-center justify-between rounded-xl border border-oro/30 bg-oro-wash px-3.5 py-3">
            <p className="text-[14px] font-medium text-grafito-deep">{nombrePaciente(paciente)}</p>
            <button type="button" onClick={() => { setPaciente(null); setTurnos([]); setTurnoId(''); }} className="text-[12.5px] underline">Cambiar</button>
          </div>
        ) : <BuscadorPaciente onElegir={setPaciente} autoFocus />}
      </div>

      {paciente && (
        <label className="block">
          <span className="etiqueta">Turno</span>
          <select className="campo" value={turnoId} onChange={e => {
            setTurnoId(e.target.value);
            const t = turnos.find(x => x.id === e.target.value);
            if (t) setMonto(String(saldoTurno(t).saldo));
          }}>
            {turnos.map(t => (
              <option key={t.id} value={t.id}>
                {fechaCorta(fechaPY(new Date(t.inicio)))} {horaPY(t.inicio)} · {cat.profesionales.find(p => p.id === t.profesional_id)?.nombre} · saldo {gs(saldoTurno(t).saldo)}
              </option>
            ))}
            <option value="">Sin turno (otro concepto)</option>
          </select>
        </label>
      )}

      {paciente && !turno && (
        <label className="block">
          <span className="etiqueta">Profesional</span>
          <select className="campo" value={profId} onChange={e => setProfId(e.target.value)}>
            {cat.profesionales.map(p => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </select>
        </label>
      )}

      <Segmentado opciones={[{ valor: 'pago', label: 'Pago' }, { valor: 'sena', label: 'Seña' }]} valor={tipo} onCambio={setTipo} />
      <input className="campo text-[18px] font-medium" inputMode="numeric" placeholder="Monto en Gs."
        value={monto ? leerGs(monto).toLocaleString('es-PY') : ''} onChange={e => setMonto(e.target.value)} />
      <div className="grid grid-cols-2 gap-1.5 sm:grid-cols-4">
        {(Object.keys(METODOS) as MetodoPago[]).map(m => (
          <button type="button" key={m} onClick={() => setMetodo(m)}
            className={`rounded-lg border py-2.5 text-[12.5px] ${metodo === m ? 'border-grafito bg-grafito text-white' : 'border-linea-fuerte bg-white'}`}>{METODOS[m]}</button>
        ))}
      </div>
      {metodo !== 'efectivo' && <input className="campo" placeholder="Referencia / N° de comprobante" value={referencia} onChange={e => setReferencia(e.target.value)} />}
      {error && <Aviso>{error}</Aviso>}
      <button disabled={guardando} className="btn-primario w-full py-3">{guardando ? 'Guardando…' : 'Registrar cobro'}</button>
    </form>
  );
}

interface Caja { desde: string | null; cantidad: number; total: number; senas: number; efectivo: number; transferencia: number; tarjeta: number; qr: number }
interface Cierre { id: string; total: number; cantidad: number; senas: number; por_metodo: Record<string, number>; efectivo_sistema: number; efectivo_contado: number | null; diferencia: number | null; notas: string | null; created_at: string }

function CierreCaja({ onCambio }: { onCambio: () => void }) {
  const [caja, setCaja] = useState<Caja | null>(null);
  const [cierres, setCierres] = useState<Cierre[]>([]);
  const [contado, setContado] = useState('');
  const [notas, setNotas] = useState('');
  const [msg, setMsg] = useState<{ tipo: 'ok' | 'error'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);

  const cargar = useCallback(async () => {
    const s = db();
    const [c, h] = await Promise.all([s.rpc('fn_caja_abierta'), s.from('cierres_caja').select('*').order('created_at', { ascending: false }).limit(30)]);
    setCaja(c.data as Caja); setCierres((h.data ?? []) as Cierre[]);
  }, []);
  useEffect(() => { cargar(); }, [cargar]);

  async function cerrar() {
    if (!caja) return;
    const efectivo = contado.trim() ? leerGs(contado) : null;
    if (!confirm(`¿Cerrar caja con ${gs(caja.total)} en ${caja.cantidad} cobros?`)) return;
    setOcupado(true); setMsg(null);
    const { error } = await db().rpc('fn_cerrar_caja', { p_efectivo_contado: efectivo, p_notas: notas || null });
    setOcupado(false);
    if (error) { setMsg({ tipo: 'error', texto: mensajeError(error) }); return; }
    setMsg({ tipo: 'ok', texto: 'Caja cerrada.' }); setContado(''); setNotas(''); cargar(); onCambio();
  }

  if (!caja) return <Cargando />;
  const dif = contado.trim() ? leerGs(contado) - Number(caja.efectivo) : null;
  return (
    <div className="grid gap-5 md:grid-cols-[1fr_1.2fr]">
      <div className="tarjeta h-fit space-y-3 p-4">
        <p className="sobretitulo">Caja abierta</p>
        <p className="text-[12.5px] text-grafito-soft">{caja.cantidad ? `${caja.cantidad} cobros desde ${fechaCorta(fechaPY(new Date(caja.desde!)))} ${horaPY(caja.desde!)}` : 'Sin cobros desde el último cierre.'}</p>
        <p className="font-serif text-[34px] leading-none text-grafito-deep">{gs(caja.total)}</p>
        <div className="grid grid-cols-2 gap-x-4 gap-y-1 text-[13px]">
          {(Object.keys(METODOS) as MetodoPago[]).map(m => (
            <p key={m} className="flex justify-between"><span className="text-grafito-soft">{METODOS[m]}</span><span>{gs(caja[m])}</span></p>
          ))}
          <p className="col-span-2 flex justify-between border-t border-linea pt-1"><span className="text-grafito-soft">Incluye señas</span><span>{gs(caja.senas)}</span></p>
        </div>
        <label className="block"><span className="etiqueta">Efectivo contado en caja (opcional)</span>
          <input className="campo" inputMode="numeric" value={contado ? leerGs(contado).toLocaleString('es-PY') : ''} onChange={e => setContado(e.target.value)} placeholder={leerGs(String(caja.efectivo)).toLocaleString('es-PY')} />
        </label>
        {dif !== null && <p className={`text-[12.5px] ${dif === 0 ? 'text-estado-confirmado' : 'text-estado-cancelado'}`}>{dif === 0 ? 'El efectivo coincide.' : `Diferencia: ${gs(dif)}`}</p>}
        <input className="campo" placeholder="Notas (opcional)" value={notas} onChange={e => setNotas(e.target.value)} />
        {msg && <Aviso tipo={msg.tipo}>{msg.texto}</Aviso>}
        <button disabled={ocupado || !caja.cantidad} onClick={cerrar} className="btn-primario w-full py-3">Cerrar caja</button>
      </div>
      <div>
        <p className="sobretitulo mb-2.5">Cierres anteriores</p>
        {cierres.length === 0 ? <div className="tarjeta px-5 py-8 text-center text-[13px] text-grafito-soft">Todavía no hay cierres de caja.</div> : (
          <ul className="tarjeta divide-y divide-linea overflow-hidden">
            {cierres.map(c => (
              <li key={c.id} className="px-4 py-3 text-[12.5px]">
                <div className="flex justify-between gap-3">
                  <span className="text-grafito-deep">{fechaCorta(fechaPY(new Date(c.created_at)))} {horaPY(c.created_at)} · {c.cantidad} cobros</span>
                  <span className="text-[14px] font-medium text-grafito-deep">{gs(c.total)}</span>
                </div>
                <p className="text-grafito-soft">
                  {(Object.keys(METODOS) as MetodoPago[]).map(m => `${METODOS[m]} ${gs(c.por_metodo?.[m] ?? 0)}`).join(' · ')}
                  {c.diferencia != null ? ` · efectivo contado ${gs(c.efectivo_contado)} (${c.diferencia === 0 ? 'sin diferencia' : `diferencia ${gs(c.diferencia)}`})` : ''}
                  {c.notas ? ` · ${c.notas}` : ''}
                </p>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}
