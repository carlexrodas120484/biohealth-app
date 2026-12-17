'use client';

import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { createClient } from '@/lib/supabase/client';
import { LogoAtomo } from '@/components/agenda/Iconos';

export default function LoginPage() {
  const router = useRouter();
  const supabase = createClient();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    setLoading(true);
    setError(null);
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    setLoading(false);
    if (error) { setError('Email o contraseña incorrectos.'); return; }
    router.push('/inicio');
    router.refresh();
  }

  async function recuperar() {
    if (!email) { setError('Escribí tu email y volvé a tocar “Olvidé mi contraseña”.'); return; }
    setError(null);
    const { error } = await supabase.auth.resetPasswordForEmail(email, { redirectTo: `${location.origin}/login` });
    setAviso(error ? null : 'Te enviamos un correo para restablecer la contraseña.');
    if (error) setError(error.message);
  }

  return (
    <div className="flex min-h-screen items-center justify-center bg-crema px-5">
      <form onSubmit={onSubmit} className="w-full max-w-sm rounded-3xl border border-linea bg-white p-8 shadow-[0_20px_60px_-30px_rgba(58,42,30,.35)]">
        <div className="mb-7 flex flex-col items-center text-center">
          <LogoAtomo className="mb-2 h-14 w-14" />
          <h1 className="font-serif text-[34px] font-medium leading-none text-grafito-deep">BioHealth</h1>
          <p className="mt-1.5 text-[10px] font-semibold uppercase tracking-[0.24em] text-oro">Medicina Avanzada</p>
        </div>

        <label className="mb-3 block">
          <span className="etiqueta">Email</span>
          <input type="email" required autoComplete="email" value={email} onChange={e => setEmail(e.target.value)} className="campo" />
        </label>
        <label className="mb-5 block">
          <span className="etiqueta">Contraseña</span>
          <input type="password" required autoComplete="current-password" value={password} onChange={e => setPassword(e.target.value)} className="campo" />
        </label>

        {error && <p className="mb-4 text-[12.5px] text-estado-cancelado">{error}</p>}
        {aviso && <p className="mb-4 text-[12.5px] text-estado-confirmado">{aviso}</p>}

        <button type="submit" disabled={loading} className="btn-primario w-full py-3">
          {loading ? 'Ingresando…' : 'Ingresar'}
        </button>
        <button type="button" onClick={recuperar} className="mt-4 w-full text-center text-[12.5px] text-grafito-soft hover:text-oro">
          Olvidé mi contraseña
        </button>
        <p className="mt-6 text-center text-[11px] text-grafito-soft">Ayolas, Misiones · Barrio San Antonio · 0973 913 205</p>
      </form>
    </div>
  );
}
