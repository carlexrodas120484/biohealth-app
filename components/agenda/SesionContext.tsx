'use client';

import { createContext, useContext } from 'react';
import type { Sesion } from '@/lib/agenda/tipos';

const Ctx = createContext<Sesion | null>(null);

export function SesionProvider({ sesion, children }: { sesion: Sesion; children: React.ReactNode }) {
  return <Ctx.Provider value={sesion}>{children}</Ctx.Provider>;
}

export function useSesion(): Sesion {
  const s = useContext(Ctx);
  if (!s) throw new Error('useSesion fuera de SesionProvider');
  return s;
}

export function useEsStaff() {
  const s = useSesion();
  return s.rol === 'admin' || s.rol === 'secretaria';
}
