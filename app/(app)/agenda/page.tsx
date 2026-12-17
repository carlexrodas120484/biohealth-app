import { Suspense } from 'react';
import { AgendaVista } from '@/components/agenda/AgendaVista';
import { Cargando } from '@/components/agenda/ui';

export const metadata = { title: 'Agenda · BioHealth' };

export default function AgendaPage() {
  return (
    <Suspense fallback={<Cargando />}>
      <AgendaVista />
    </Suspense>
  );
}
