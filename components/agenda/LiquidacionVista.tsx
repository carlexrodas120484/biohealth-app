'use client';

import { useCallback, useEffect, useState } from 'react';
import { db } from '@/lib/agenda/db';
import { cargarCatalogo, type Catalogo } from '@/lib/agenda/datos';
import { gs, mensajeError } from '@/lib/agenda/formato';
import { fechaCorta, fechaPY, sumarDias } from '@/lib/agenda/tiempo';
import { useSesion } from './SesionContext';
import { Aviso, Cargando, Metrica, Titulo } from './ui';

interface FilaPreview { profesional_id: string; nombre: string; porcentaje: number; cantidad_pagos: number; total_cobrado: number; monto_profesional: number; monto_clinica: number }
interface Liquidacion { id: string; profesional_id: string; desde: string; hasta: string; total_cobrado: number; monto_profesional: number; monto_clinica: number; cantidad_pagos: number; estado: 'pendiente' | 'pagada'; pagada_at: string | null; created_at: string }

function mesAnterior(hoy: string): [string, string] {
  const primero = hoy.slice(0, 8) + '01';
  const fin = sumarDias(primero, -1);
  return [fin.slice(0, 8) + '01', fin];
}

export function LiquidacionVista() {
  const sesion = useSesion();
  const admin = sesion.rol === 'admin';
  const hoy = fechaPY();
  const [desde, setDesde] = useState(hoy.slice(0, 8) + '01');
  const [hasta, setHasta] = useState(hoy);
  const [cat, setCat] = useState<Catalogo | null>(null);
  const [filas, setFilas] = useState<FilaPreview[] | null>(null);
  const [historial, setHistorial] = useState<Liquidacion[]>([]);
  const [msg, setMsg] = useState<{ tipo: 'ok' | 'error'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState<string | null>(null);

  const cargar = useCallback(async () => {
    const s = db();
    const [c, p, h] = await Promise.all([
      cargarCatalogo(),
      s.rpc('fn_liquidacion_preview', { p_desde: desde, p_hasta: hasta }),
      s.from('liquidaciones').select('*').order('created_at', { ascending: false }).limit(50),
    ]);
    setCat(c);
    let f = ((p.data ?? []) as FilaPreview[]).map(x => ({ ...x, total_cobrado: Number(x.total_cobrado), monto_profesional: Number(x.monto_profesional), monto_clinica: Number(x.monto_clinica), cantidad_pagos: Number(x.cantidad_pagos) }));
    if (!admin) f = f.filter(x => x.profesional_id === sesion.profesionalId);
    setFilas(f);
    setHistorial((h.data ?? []) as Liquidacion[]);
  }, [desde, hasta, admin, sesion.profesionalId]);

  useEffect(() => { cargar(); }, [cargar]);

  async function cerrar(f: FilaPreview) {
    if (!confirm(`¿Cerrar la liquidación de ${f.nombre} del ${fechaCorta(desde)} al ${fechaCorta(hasta)}?\nLe corresponden ${gs(f.monto_profesional)}. Los cobros incluidos quedarán bloqueados.`)) return;
    setOcupado(f.profesional_id); setMsg(null);
    const { error } = await db().rpc('fn_cerrar_liquidacion', { p_profesional: f.profesional_id, p_desde: desde, p_hasta: hasta, p_notas: null });
    setOcupado(null);
    setMsg(error ? { tipo: 'error', texto: mensajeError(error) } : { tipo: 'ok', texto: `Liquidación de ${f.nombre} cerrada.` });
    cargar();
  }

  async function marcarPagada(l: Liquidacion) {
    const { error } = await db().from('liquidaciones').update({ estado: 'pagada', pagada_at: new Date().toISOString() }).eq('id', l.id);
    if (error) setMsg({ tipo: 'error', texto: mensajeError(error) }); else cargar();
  }

  const conMov = (filas ?? []).filter(f => f.total_cobrado > 0);
  const tot = conMov.reduce((a, f) => ({ t: a.t + f.total_cobrado, p: a.p + f.monto_profesional, c: a.c + f.monto_clinica }), { t: 0, p: 0, c: 0 });
  const nombre = (id: string) => cat?.profesionales.find(p => p.id === id)?.nombre ?? '—';

  return (
    <div>
      <Titulo titulo="Liquidación" sub={admin ? 'Porcentajes y pago a cada profesional' : 'Tus cobros y liquidaciones'} />

      <div className="mb-4 flex flex-wrap items-center gap-2">
        <button onClick={() => { setDesde(hoy.slice(0, 8) + '01'); setHasta(hoy); }} className="rounded-full border border-linea-fuerte bg-white px-3 py-1.5 text-[12.5px]">Este mes</button>
        <button onClick={() => { const [a, b] = mesAnterior(hoy); setDesde(a); setHasta(b); }} className="rounded-full border border-linea-fuerte bg-white px-3 py-1.5 text-[12.5px]">Mes anterior</button>
        <div className="flex items-center gap-1.5">
          <input type="date" className="campo w-auto py-1.5" value={desde} onChange={e => setDesde(e.target.value)} />
          <span className="text-grafito-soft">a</span>
          <input type="date" className="campo w-auto py-1.5" value={hasta} onChange={e => setHasta(e.target.value)} />
        </div>
      </div>

      <div className="mb-5 grid grid-cols-1 gap-2.5 sm:grid-cols-3">
        <Metrica titulo="Cobrado sin liquidar" valor={<span className="text-[24px]">{gs(tot.t)}</span>} />
        <Metrica titulo={admin ? 'Corresponde a profesionales' : 'Te corresponde'} valor={<span className="text-[24px]">{gs(tot.p)}</span>} destacado />
        <Metrica titulo="Corresponde a la clínica" valor={<span className="text-[24px]">{gs(tot.c)}</span>} />
      </div>

      {msg && <div className="mb-4"><Aviso tipo={msg.tipo}>{msg.texto}</Aviso></div>}

      {!filas ? <Cargando /> : (
        <div className="tarjeta mb-6 overflow-x-auto">
          <table className="w-full min-w-[640px] text-[13px]">
            <thead>
              <tr className="border-b border-linea text-left text-[10.5px] uppercase tracking-wider text-grafito-soft">
                <th className="px-4 py-3 font-normal">Profesional</th>
                <th className="px-4 py-3 text-right font-normal">Cobros</th>
                <th className="px-4 py-3 text-right font-normal">Total</th>
                <th className="px-4 py-3 text-right font-normal">% prof.</th>
                <th className="px-4 py-3 text-right font-normal">Profesional</th>
                <th className="px-4 py-3 text-right font-normal">Clínica</th>
                {admin && <th className="px-4 py-3" />}
              </tr>
            </thead>
            <tbody>
              {filas.map(f => (
                <tr key={f.profesional_id} className={`border-b border-linea last:border-none ${f.total_cobrado ? '' : 'text-grafito-soft'}`}>
                  <td className="px-4 py-3">{f.nombre}</td>
                  <td className="px-4 py-3 text-right">{f.cantidad_pagos}</td>
                  <td className="px-4 py-3 text-right">{gs(f.total_cobrado)}</td>
                  <td className="px-4 py-3 text-right">{Number(f.porcentaje)}%</td>
                  <td className="px-4 py-3 text-right font-medium">{gs(f.monto_profesional)}</td>
                  <td className="px-4 py-3 text-right">{gs(f.monto_clinica)}</td>
                  {admin && (
                    <td className="px-4 py-2 text-right">
                      {f.total_cobrado > 0 && (
                        <button disabled={ocupado === f.profesional_id} onClick={() => cerrar(f)} className="btn-oro py-1.5 text-[12px]">Liquidar</button>
                      )}
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
          <p className="border-t border-linea px-4 py-2.5 text-[11.5px] text-grafito-soft">
            El porcentaje se toma de cada cobro al momento de registrarlo (servicio o profesional). Cambiarlo en Configuración afecta sólo a cobros nuevos.
          </p>
        </div>
      )}

      <p className="sobretitulo mb-2.5">Historial de liquidaciones</p>
      {historial.length === 0 ? (
        <div className="tarjeta px-6 py-8 text-center text-[13px] text-grafito-soft">Todavía no hay liquidaciones cerradas.</div>
      ) : (
        <div className="tarjeta overflow-hidden">
          <ul className="divide-y divide-linea">
            {historial.map(l => (
              <li key={l.id} className="flex flex-wrap items-center gap-3 px-4 py-3">
                <span className="min-w-0 flex-1">
                  <span className="block text-[13.5px] text-grafito-deep">{nombre(l.profesional_id)}</span>
                  <span className="block text-[11.5px] text-grafito-soft">{fechaCorta(l.desde)} al {fechaCorta(l.hasta)} · {l.cantidad_pagos} cobros · total {gs(l.total_cobrado)}</span>
                </span>
                <span className="text-right">
                  <span className="block text-[14px] font-medium text-grafito-deep">{gs(l.monto_profesional)}</span>
                  <span className={`block text-[11px] ${l.estado === 'pagada' ? 'text-estado-confirmado' : 'text-estado-pendiente'}`}>
                    {l.estado === 'pagada' ? `Pagada ${l.pagada_at ? fechaCorta(fechaPY(new Date(l.pagada_at))) : ''}` : 'Pendiente de pago'}
                  </span>
                </span>
                {admin && l.estado === 'pendiente' && (
                  <button onClick={() => marcarPagada(l)} className="btn-borde py-1.5 text-[12px]">Marcar pagada</button>
                )}
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}
