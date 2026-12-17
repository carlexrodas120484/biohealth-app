'use client';

import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useState } from 'react';
import type { Sesion } from '@/lib/agenda/tipos';
import { db } from '@/lib/agenda/db';
import { SesionProvider } from './SesionContext';
import {
  IconoAgenda, IconoClinica, IconoCobros, IconoConfig, IconoInicio, IconoLiquidacion,
  IconoMas, IconoPacientes, IconoSalir, IconoWhatsApp, IconoX, LogoAtomo,
} from './Iconos';
import { RegistrarSW } from './RegistrarSW';

type Item = { href: string; label: string; Icono: (p: { className?: string }) => JSX.Element };

const ETIQUETA_ROL = { admin: 'Administrador', secretaria: 'Secretaría', profesional: 'Profesional' } as const;

function itemsPara(s: Sesion): { principales: Item[]; extra: Item[] } {
  const principales: Item[] = [
    { href: '/inicio', label: 'Inicio', Icono: IconoInicio },
    { href: '/agenda', label: 'Agenda', Icono: IconoAgenda },
    { href: '/pacientes', label: 'Pacientes', Icono: IconoPacientes },
    { href: '/cobros', label: 'Cobros', Icono: IconoCobros },
    { href: '/recordatorios', label: 'WhatsApp', Icono: IconoWhatsApp },
  ];
  const extra: Item[] = [];
  if (s.rol !== 'secretaria') extra.push({ href: '/liquidacion', label: 'Liquidación', Icono: IconoLiquidacion });
  extra.push({ href: '/configuracion', label: s.rol === 'admin' ? 'Configuración' : 'Jornadas y horarios', Icono: IconoConfig });
  if (s.rol !== 'secretaria') extra.push({ href: '/dashboard', label: 'Módulo clínico', Icono: IconoClinica });
  return { principales, extra };
}

export function Shell({ sesion, children }: { sesion: Sesion; children: React.ReactNode }) {
  const path = usePathname();
  const router = useRouter();
  const [masAbierto, setMasAbierto] = useState(false);
  const { principales, extra } = itemsPara(sesion);
  const activo = (href: string) => path === href || path.startsWith(href + '/');

  async function salir() {
    await db().auth.signOut();
    router.push('/login');
    router.refresh();
  }

  return (
    <SesionProvider sesion={sesion}>
      <RegistrarSW />
      <div className="min-h-screen bg-crema text-grafito md:flex">
        {/* -------- barra lateral (computadora) -------- */}
        <aside className="sticky top-0 hidden h-screen w-[230px] shrink-0 flex-col border-r border-linea bg-white px-3.5 py-5 md:flex">
          <Link href="/inicio" className="mb-7 flex items-center gap-2.5 px-2">
            <LogoAtomo className="h-9 w-9" />
            <div className="leading-tight">
              <p className="font-serif text-[22px] font-medium text-grafito-deep">BioHealth</p>
              <p className="text-[9.5px] font-semibold uppercase tracking-[0.2em] text-oro">Medicina Avanzada</p>
            </div>
          </Link>
          <nav className="space-y-0.5">
            {[...principales, ...extra].map(({ href, label, Icono }) => (
              <Link
                key={href}
                href={href}
                className={`flex items-center gap-3 rounded-lg px-3 py-2.5 text-[13.5px] transition ${
                  activo(href) ? 'bg-crema font-medium text-grafito-deep' : 'text-grafito-mid hover:bg-crema/70'
                }`}
              >
                <Icono className={`h-[19px] w-[19px] ${activo(href) ? 'text-oro' : 'text-grafito-soft'}`} />
                {label}
              </Link>
            ))}
          </nav>
          <div className="mt-auto border-t border-linea px-2 pt-4">
            <p className="truncate text-[13px] font-medium text-grafito">{sesion.nombre}</p>
            <p className="text-[11px] text-grafito-soft">{ETIQUETA_ROL[sesion.rol]}</p>
            <button onClick={salir} className="mt-3 flex items-center gap-2 text-[12.5px] text-grafito-soft hover:text-grafito">
              <IconoSalir className="h-4 w-4" /> Cerrar sesión
            </button>
          </div>
        </aside>

        {/* -------- encabezado (celular) -------- */}
        <header className="pt-safe sticky top-0 z-30 flex items-center gap-2.5 border-b border-linea bg-white/95 px-4 py-2.5 backdrop-blur md:hidden">
          <LogoAtomo className="h-7 w-7" />
          <div className="leading-tight">
            <p className="font-serif text-[19px] font-medium text-grafito-deep">BioHealth</p>
            <p className="-mt-0.5 text-[8.5px] font-semibold uppercase tracking-[0.2em] text-oro">Medicina Avanzada</p>
          </div>
          <span className="ml-auto rounded-full bg-crema px-2.5 py-1 text-[11px] text-grafito-mid">{ETIQUETA_ROL[sesion.rol]}</span>
        </header>

        <main className="min-w-0 flex-1 px-4 pb-28 pt-4 md:px-8 md:pb-10 md:pt-7">{children}</main>

        {/* -------- barra inferior (celular) -------- */}
        <nav className="pb-safe fixed inset-x-0 bottom-0 z-40 border-t border-linea bg-white/95 backdrop-blur md:hidden">
          <div className="grid grid-cols-6">
            {principales.map(({ href, label, Icono }) => (
              <Link key={href} href={href} className={`flex flex-col items-center gap-0.5 py-2 text-[10px] ${activo(href) ? 'text-grafito-deep' : 'text-grafito-soft'}`}>
                <Icono className={`h-[22px] w-[22px] ${activo(href) ? 'text-oro' : ''}`} />
                {label}
              </Link>
            ))}
            <button onClick={() => setMasAbierto(true)} className="flex flex-col items-center gap-0.5 py-2 text-[10px] text-grafito-soft">
              <IconoMas className="h-[22px] w-[22px]" />
              Más
            </button>
          </div>
        </nav>

        {masAbierto && (
          <div className="fixed inset-0 z-50 flex items-end bg-grafito-deep/40 md:hidden" onClick={() => setMasAbierto(false)}>
            <div className="pb-safe w-full rounded-t-3xl bg-white p-4" onClick={e => e.stopPropagation()}>
              <div className="mb-3 flex items-center justify-between px-1">
                <div>
                  <p className="text-[14px] font-medium">{sesion.nombre}</p>
                  <p className="text-[11.5px] text-grafito-soft">{sesion.email}</p>
                </div>
                <button onClick={() => setMasAbierto(false)} className="rounded-full p-2 text-grafito-soft" aria-label="Cerrar">
                  <IconoX />
                </button>
              </div>
              {extra.map(({ href, label, Icono }) => (
                <Link key={href} href={href} onClick={() => setMasAbierto(false)} className="flex items-center gap-3 rounded-xl px-3 py-3.5 text-[15px] active:bg-crema">
                  <Icono className="h-5 w-5 text-oro" /> {label}
                </Link>
              ))}
              <button onClick={salir} className="flex w-full items-center gap-3 rounded-xl px-3 py-3.5 text-[15px] text-grafito-mid active:bg-crema">
                <IconoSalir className="h-5 w-5" /> Cerrar sesión
              </button>
            </div>
          </div>
        )}
      </div>
    </SesionProvider>
  );
}
