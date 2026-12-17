import { redirect } from 'next/navigation';
import { LiquidacionVista } from '@/components/agenda/LiquidacionVista';
import { obtenerSesion } from '@/lib/agenda/sesion';

export const metadata = { title: 'Liquidación · BioHealth' };

export default async function LiquidacionPage() {
  const { sesion } = await obtenerSesion();
  if (sesion?.rol === 'secretaria') redirect('/inicio');
  return <LiquidacionVista />;
}
