import { createClient } from '@/lib/supabase/server';
import type { RolAgenda, Sesion } from './tipos';

const MAPA_ROL: Record<string, RolAgenda> = {
  medico_titular: 'admin',
  recepcion: 'secretaria',
  medico_invitado: 'profesional',
};

export const ETIQUETA_ROL: Record<RolAgenda, string> = {
  admin: 'Administrador',
  secretaria: 'Secretaría',
  profesional: 'Profesional',
};

export const ROL_DB: Record<RolAgenda, string> = {
  admin: 'medico_titular',
  secretaria: 'recepcion',
  profesional: 'medico_invitado',
};

/** Sesión del usuario autenticado con su rol en la agenda (o null) */
export async function obtenerSesion(): Promise<{ sesion: Sesion | null; email: string | null }> {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return { sesion: null, email: null };

  const { data: u } = await (supabase as any)
    .from('usuarios').select('id, nombre, rol, tenant_id, activo').eq('auth_id', user.id).maybeSingle();
  if (!u || !u.activo || !MAPA_ROL[u.rol]) return { sesion: null, email: user.email ?? null };

  const { data: prof } = await (supabase as any)
    .from('profesionales').select('id').eq('usuario_id', u.id).maybeSingle();

  return {
    email: user.email ?? null,
    sesion: {
      usuarioId: u.id,
      nombre: u.nombre,
      email: user.email ?? '',
      rol: MAPA_ROL[u.rol],
      tenantId: u.tenant_id,
      profesionalId: prof?.id ?? null,
    },
  };
}
