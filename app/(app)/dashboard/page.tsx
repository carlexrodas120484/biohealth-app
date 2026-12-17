import { fechaPY, horaPY, rangoDia } from '@/lib/agenda/tiempo';
import { createClient } from '@/lib/supabase/server';

export default async function DashboardPage() {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();

  const { count: pacientesActivos } = await supabase
    .from('pacientes').select('id', { count: 'exact', head: true }).is('deleted_at', null);

  const hoyPY = fechaPY();
  const { desde, hasta } = rangoDia(hoyPY);
  const { data: turnosAgenda } = await (supabase as any)
    .from('turnos').select('id, inicio, estado, motivo, pacientes(nombre, apellido), profesionales(nombre)')
    .gte('inicio', desde).lt('inicio', hasta).neq('estado', 'cancelado').order('inicio');
  const turnosHoy = (turnosAgenda ?? []).map((t: any) => ({
    id: t.id,
    hora: horaPY(t.inicio),
    pacientes: { nombre: `${t.pacientes?.nombre ?? ''} ${t.pacientes?.apellido ?? ''}`.trim() },
    tipo: t.motivo || t.profesionales?.nombre,
  }));

  return (
    <div>
      <h1 className="mb-1 font-serif text-3xl text-choco-deep">
        Buenos días{user?.email ? `, ${user.email.split('@')[0]}` : ''}
      </h1>
      <p className="mb-6 text-[12.5px] text-choco-soft">
        {new Date().toLocaleDateString('es-PY', { weekday: 'long', day: 'numeric', month: 'long' })}
      </p>

      <div className="grid grid-cols-4 gap-3.5">
        <div className="rounded-card border border-linea bg-white p-4">
          <p className="text-[11px] text-choco-soft">Pacientes activos</p>
          <p className="mt-1 font-serif text-4xl text-choco-deep">{pacientesActivos ?? 0}</p>
        </div>
        <div className="rounded-card border border-linea bg-white p-4">
          <p className="text-[11px] text-choco-soft">Turnos hoy</p>
          <p className="mt-1 font-serif text-4xl text-choco-deep">{turnosHoy?.length ?? 0}</p>
        </div>
      </div>

      {turnosHoy && turnosHoy.length > 0 && (
        <div className="mt-5 rounded-card border border-linea bg-white p-5">
          <p className="mb-3 text-[9.5px] font-semibold uppercase tracking-wider text-oro">Agenda de hoy</p>
          {turnosHoy.map((t: any) => (
            <div key={t.id} className="flex gap-3 border-t border-linea py-2.5 text-[13.5px] first:border-none">
              <span className="w-14 font-mono text-choco-soft">{t.hora}</span>
              <span>{t.pacientes?.nombre}</span>
              <span className="ml-auto text-choco-soft">{t.tipo}</span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
