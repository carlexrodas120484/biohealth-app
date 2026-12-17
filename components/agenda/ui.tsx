'use client';

import { useEffect } from 'react';
import { ESTADOS } from '@/lib/agenda/formato';
import type { EstadoTurno } from '@/lib/agenda/tipos';
import { IconoX } from './Iconos';

export function Modal({
  abierto, onCerrar, titulo, subtitulo, children, ancho = 'md:max-w-lg',
}: {
  abierto: boolean; onCerrar: () => void; titulo: string; subtitulo?: React.ReactNode; children: React.ReactNode; ancho?: string;
}) {
  useEffect(() => {
    if (!abierto) return;
    const esc = (e: KeyboardEvent) => e.key === 'Escape' && onCerrar();
    document.addEventListener('keydown', esc);
    const prev = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => { document.removeEventListener('keydown', esc); document.body.style.overflow = prev; };
  }, [abierto, onCerrar]);

  if (!abierto) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-grafito-deep/40 md:items-center md:p-6" onMouseDown={onCerrar}>
      <div
        role="dialog" aria-modal="true" aria-label={titulo}
        onMouseDown={e => e.stopPropagation()}
        className={`pb-safe flex max-h-[92vh] w-full flex-col rounded-t-3xl bg-white shadow-2xl md:rounded-3xl ${ancho}`}
      >
        <div className="flex items-start gap-3 border-b border-linea px-5 pb-3.5 pt-4">
          <div className="min-w-0 flex-1">
            <h2 className="font-serif text-[23px] font-medium leading-tight text-grafito-deep">{titulo}</h2>
            {subtitulo && <div className="mt-0.5 text-[12.5px] text-grafito-soft">{subtitulo}</div>}
          </div>
          <button onClick={onCerrar} className="-mr-1.5 rounded-full p-2 text-grafito-soft hover:bg-crema" aria-label="Cerrar">
            <IconoX />
          </button>
        </div>
        <div className="overflow-y-auto px-5 py-4">{children}</div>
      </div>
    </div>
  );
}

export function BadgeEstado({ estado, pequeno }: { estado: EstadoTurno | 'libre'; pequeno?: boolean }) {
  const e = ESTADOS[estado];
  return (
    <span className={`inline-flex items-center gap-1.5 whitespace-nowrap rounded-full border ${e.clase} ${pequeno ? 'px-2 py-0.5 text-[10.5px]' : 'px-2.5 py-1 text-[11.5px]'} font-medium`}>
      <span className={`h-1.5 w-1.5 rounded-full ${e.punto}`} />
      {e.label}
    </span>
  );
}

export function Leyenda() {
  return (
    <div className="flex flex-wrap gap-1.5">
      {(['libre', 'por_confirmar', 'confirmado', 'en_espera', 'atendido', 'ausente', 'cancelado'] as const).map(k => (
        <BadgeEstado key={k} estado={k} pequeno />
      ))}
    </div>
  );
}

export function Metrica({ titulo, valor, detalle, destacado }: { titulo: string; valor: React.ReactNode; detalle?: React.ReactNode; destacado?: boolean }) {
  return (
    <div className={`rounded-2xl border p-4 ${destacado ? 'border-oro/30 bg-oro-wash' : 'border-linea bg-white'}`}>
      <p className="text-[11.5px] text-grafito-soft">{titulo}</p>
      <p className="mt-1 font-serif text-[30px] font-medium leading-none text-grafito-deep md:text-[34px]">{valor}</p>
      {detalle && <p className="mt-1.5 text-[11px] text-grafito-soft">{detalle}</p>}
    </div>
  );
}

export function Segmentado<T extends string>({
  opciones, valor, onCambio, className = '',
}: { opciones: { valor: T; label: string }[]; valor: T; onCambio: (v: T) => void; className?: string }) {
  return (
    <div className={`flex rounded-xl bg-crema p-1 ${className}`}>
      {opciones.map(o => (
        <button
          key={o.valor} type="button" onClick={() => onCambio(o.valor)}
          className={`flex-1 rounded-lg px-2.5 py-2 text-[12.5px] transition ${valor === o.valor ? 'bg-white font-medium text-grafito-deep shadow-sm' : 'text-grafito-mid'}`}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function Aviso({ tipo = 'error', children }: { tipo?: 'error' | 'ok' | 'info'; children: React.ReactNode }) {
  const c = tipo === 'error'
    ? 'border-estado-cancelado/25 bg-estado-cancelado-bg text-estado-cancelado'
    : tipo === 'ok' ? 'border-estado-confirmado/25 bg-estado-confirmado-bg text-estado-confirmado'
    : 'border-oro/25 bg-oro-wash text-grafito-mid';
  return <div className={`rounded-xl border px-3.5 py-2.5 text-[13px] ${c}`}>{children}</div>;
}

export function Cargando({ texto = 'Cargando…' }: { texto?: string }) {
  return <p className="py-10 text-center text-[13px] text-grafito-soft">{texto}</p>;
}

export function Titulo({ titulo, sub, acciones }: { titulo: string; sub?: React.ReactNode; acciones?: React.ReactNode }) {
  return (
    <div className="mb-4 flex flex-wrap items-end justify-between gap-3 md:mb-6">
      <div>
        <h1 className="font-serif text-[30px] font-medium leading-tight text-grafito-deep md:text-[36px]">{titulo}</h1>
        {sub && <p className="mt-0.5 text-[13px] text-grafito-soft">{sub}</p>}
      </div>
      {acciones && <div className="flex flex-wrap gap-2">{acciones}</div>}
    </div>
  );
}
