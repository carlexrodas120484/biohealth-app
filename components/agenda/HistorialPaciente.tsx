'use client';

import { useCallback, useEffect, useState } from 'react';
import { db, SELECT_TURNO } from '@/lib/agenda/db';
import { cargarCatalogo, type Catalogo } from '@/lib/agenda/datos';
import { gs, METODOS } from '@/lib/agenda/formato';
import { fechaCorta, fechaPY, horaPY } from '@/lib/agenda/tiempo';
import { saldoTurno, type Pago, type Turno } from '@/lib/agenda/tipos';
import { DetalleTurno } from './DetalleTurno';
import { useSesion } from './SesionContext';
import { BadgeEstado, Cargando, Modal } from './ui';

/** Historial de turnos y pagos del paciente, dentro de su ficha */
export function HistorialPaciente({ pacienteId }: { pacienteId: string }) {
  const sesion = useSesion();
  const [turnos, setTurnos] = useState<Turno[] | null>(null);
  const [pagos, setPagos] = useState<Pago[]>([]);
  const [cat, setCat] = useState<Catalogo | null>(null);
  const [selId, setSelId] = useState<string | null>(null);

  const cargar = useCallback(async () => {
    const s = db();
    const [t, p, c] = await Promise.all([
      s.from('turnos').select(SELECT_TURNO).eq('paciente_id', pacienteId).order('inicio', { ascending: false }).limit(200),
      s.from('pagos').select('*').eq('paciente_id', pacienteId).order('fecha', { ascending: false }).limit(200),
      cargarCatalogo(),
    ]);
    setTurnos((t.data ?? []) as unknown as Turno[]); setPagos((p.data ?? []) as Pago[]); setCat(c);
  }, [pacienteId]);

  useEffect(() => { cargar(); }, [cargar]);

  if (!turnos || !cat) return <section className="tarjeta"><Cargando /></section>;

  const prof = (id: string) => cat.profesionales.find(p => p.id === id);
  const atendidos = turnos.filter(t => t.estado === 'atendido').length;
  const ausencias = turnos.filter(t => t.estado === 'ausente').length;
  const totalPagado = pagos.filter(p => !p.anulado).reduce((s, p) => s + Number(p.monto), 0);
  const saldoPend = turnos.filter(t => t.estado === 'atendido').reduce((s, t) => s + saldoTurno(t).saldo, 0);
  const sel = turnos.find(t => t.id === selId);

  return (
    <section className="tarjeta overflow-hidden">
      <div className="border-b border-linea px-5 py-4">
        <p className="sobretitulo mb-3">Turnos y pagos</p>
        <div className="grid grid-cols-2 gap-3 text-[12.5px] sm:grid-cols-4">
          <div><p className="text-grafito-soft">Turnos</p><p className="text-[18px] font-medium text-grafito-deep">{turnos.length}</p></div>
          <div><p className="text-grafito-soft">Atendidos · ausencias</p><p className="text-[18px] font-medium text-grafito-deep">{atendidos} · {ausencias}</p></div>
          <div><p className="text-grafito-soft">Total pagado</p><p className="text-[18px] font-medium text-grafito-deep">{gs(totalPagado)}</p></div>
          <div><p className="text-grafito-soft">Saldo pendiente</p><p className={`text-[18px] font-medium ${saldoPend ? 'text-estado-pendiente' : 'text-grafito-deep'}`}>{gs(saldoPend)}</p></div>
        </div>
      </div>

      {turnos.length === 0 ? (
        <p className="px-5 py-8 text-center text-[13px] text-grafito-soft">Todavía no tiene turnos.</p>
      ) : (
        <ul className="divide-y divide-linea">
          {turnos.map(t => {
            const { pagado, saldo } = saldoTurno(t);
            return (
              <li key={t.id}>
                <button onClick={() => setSelId(t.id)} className="flex w-full items-center gap-3 px-5 py-3 text-left hover:bg-crema">
                  <span className="w-[86px] shrink-0 text-[12.5px] text-grafito-mid">
                    {fechaCorta(fechaPY(new Date(t.inicio)))}<br /><span className="font-mono text-grafito-soft">{horaPY(t.inicio)}</span>
                  </span>
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[13.5px] text-grafito-deep">{prof(t.profesional_id)?.nombre}</span>
                    <span className="block truncate text-[11.5px] text-grafito-soft">
                      {t.motivo ? `${t.motivo} · ` : ''}{pagado ? `Pagó ${gs(pagado)}` : 'Sin pagos'}{saldo && t.estado === 'atendido' ? ` · debe ${gs(saldo)}` : ''}
                    </span>
                  </span>
                  <BadgeEstado estado={t.estado} pequeno />
                </button>
              </li>
            );
          })}
        </ul>
      )}

      {sesion.rol !== 'profesional' && pagos.length > 0 && (
        <details className="border-t border-linea px-5 py-3 text-[12.5px]">
          <summary className="cursor-pointer text-grafito-mid">Detalle de pagos ({pagos.length})</summary>
          <ul className="mt-2 space-y-1">
            {pagos.map(p => (
              <li key={p.id} className={`flex justify-between gap-3 ${p.anulado ? 'text-grafito-soft line-through' : 'text-grafito'}`}>
                <span>{fechaCorta(fechaPY(new Date(p.fecha)))} · {p.tipo === 'sena' ? 'Seña' : 'Pago'} · {METODOS[p.metodo]}</span>
                <span>{gs(p.monto)}</span>
              </li>
            ))}
          </ul>
        </details>
      )}

      <Modal abierto={!!sel} onCerrar={() => setSelId(null)} titulo="Turno">
        {sel && <DetalleTurno turno={sel} profesional={prof(sel.profesional_id)} config={cat.config} onCambio={cargar} onCerrar={() => setSelId(null)} />}
      </Modal>
    </section>
  );
}
