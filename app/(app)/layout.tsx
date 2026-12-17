import { redirect } from 'next/navigation';
import { obtenerSesion } from '@/lib/agenda/sesion';
import { Shell } from '@/components/agenda/Shell';

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const { sesion, email } = await obtenerSesion();
  if (!email) redirect('/login');

  if (!sesion) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-crema px-6">
        <div className="tarjeta max-w-md p-7 text-center">
          <p className="sobretitulo mb-2">BioHealth – Medicina Avanzada</p>
          <h1 className="mb-2 font-serif text-2xl text-grafito-deep">Usuario sin acceso todavía</h1>
          <p className="text-[13.5px] text-grafito-mid">
            Ingresaste como <b>{email}</b>, pero tu usuario aún no está habilitado en el consultorio.
            Pedile al administrador que te asigne un rol (Secretaría o Profesional).
          </p>
        </div>
      </div>
    );
  }

  return <Shell sesion={sesion}>{children}</Shell>;
}
