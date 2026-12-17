import { Suspense } from 'react';
import { ConfiguracionVista } from '@/components/agenda/ConfiguracionVista';
import { Cargando } from '@/components/agenda/ui';

export const metadata = { title: 'Configuración · BioHealth' };

export default function ConfiguracionPage() {
  return (
    <Suspense fallback={<Cargando />}>
      <ConfiguracionVista />
    </Suspense>
  );
}
