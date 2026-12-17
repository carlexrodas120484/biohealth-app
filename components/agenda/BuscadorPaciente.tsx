'use client';

import { useEffect, useRef, useState } from 'react';
import { buscarPacientes } from '@/lib/agenda/datos';
import { nombrePaciente } from '@/lib/agenda/formato';
import type { PacienteMini } from '@/lib/agenda/tipos';
import { IconoBuscar } from './Iconos';

/** Buscador por nombre, cédula o teléfono con resultados en vivo */
export function BuscadorPaciente({
  onElegir, autoFocus, placeholder = 'Buscar por nombre, cédula o teléfono…', onTexto,
}: { onElegir: (p: PacienteMini) => void; autoFocus?: boolean; placeholder?: string; onTexto?: (q: string) => void }) {
  const [q, setQ] = useState('');
  const [res, setRes] = useState<PacienteMini[]>([]);
  const [buscando, setBuscando] = useState(false);
  const ultimo = useRef(0);

  useEffect(() => {
    onTexto?.(q);
    if (q.trim().length < 2) { setRes([]); return; }
    const id = ++ultimo.current;
    setBuscando(true);
    const t = setTimeout(async () => {
      const r = await buscarPacientes(q);
      if (id === ultimo.current) { setRes(r); setBuscando(false); }
    }, 220);
    return () => clearTimeout(t);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [q]);

  return (
    <div>
      <div className="relative">
        <IconoBuscar className="pointer-events-none absolute left-3 top-1/2 h-[18px] w-[18px] -translate-y-1/2 text-grafito-soft" />
        <input
          value={q} onChange={e => setQ(e.target.value)} autoFocus={autoFocus} placeholder={placeholder}
          className="campo pl-10" inputMode="search" autoComplete="off"
        />
      </div>
      {q.trim().length >= 2 && (
        <div className="mt-2 overflow-hidden rounded-xl border border-linea">
          {res.map(p => (
            <button
              key={p.id} type="button" onClick={() => onElegir(p)}
              className="flex w-full items-center justify-between gap-3 border-b border-linea bg-white px-3.5 py-3 text-left last:border-none hover:bg-crema active:bg-crema"
            >
              <span className="text-[14px] text-grafito-deep">{nombrePaciente(p)}</span>
              <span className="shrink-0 text-[11.5px] text-grafito-soft">
                {[p.documento && `CI ${p.documento}`, p.telefono].filter(Boolean).join(' · ') || 'sin datos'}
              </span>
            </button>
          ))}
          {!buscando && res.length === 0 && (
            <p className="bg-white px-3.5 py-3 text-[12.5px] text-grafito-soft">Sin resultados. Podés registrarlo como paciente nuevo.</p>
          )}
          {buscando && res.length === 0 && <p className="bg-white px-3.5 py-3 text-[12.5px] text-grafito-soft">Buscando…</p>}
        </div>
      )}
    </div>
  );
}
