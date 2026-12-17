import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { createClient, createServiceClient } from '@/lib/supabase/server';
import { ROL_DB } from '@/lib/agenda/sesion';

const Esquema = z.object({
  email: z.string().trim().toLowerCase().email('Email inválido'),
  nombre: z.string().trim().min(2, 'Escribí el nombre').max(100),
  password: z.string().min(8, 'La contraseña temporal debe tener al menos 8 caracteres').max(72),
  rol: z.enum(['admin', 'secretaria', 'profesional']),
  profesional_id: z.string().uuid().optional().or(z.literal('')),
});

/**
 * Alta de usuarios de la agenda. Sólo el administrador del consultorio.
 * Necesita SUPABASE_SERVICE_ROLE_KEY (crear cuentas en Supabase Auth no
 * se puede con la clave pública). El nuevo usuario queda en el mismo
 * consultorio que quien lo crea.
 */
export async function POST(req: NextRequest) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return NextResponse.json({ error: 'No autenticado' }, { status: 401 });

  const { data: yo } = await (supabase as any)
    .from('usuarios').select('tenant_id, rol, activo').eq('auth_id', user.id).maybeSingle();
  if (!yo || !yo.activo || yo.rol !== 'medico_titular') {
    return NextResponse.json({ error: 'Sólo el administrador puede crear usuarios' }, { status: 403 });
  }

  const parsed = Esquema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) {
    const primero = Object.values(parsed.error.flatten().fieldErrors).flat()[0];
    return NextResponse.json({ error: primero ?? 'Datos inválidos' }, { status: 422 });
  }
  const d = parsed.data;

  if (!process.env.SUPABASE_SERVICE_ROLE_KEY) {
    return NextResponse.json({ error: 'Falta configurar SUPABASE_SERVICE_ROLE_KEY en Vercel para crear usuarios.' }, { status: 500 });
  }
  const admin = createServiceClient();

  const { data: creado, error: errAuth } = await admin.auth.admin.createUser({
    email: d.email, password: d.password, email_confirm: true, user_metadata: { name: d.nombre },
  });
  if (errAuth || !creado?.user) {
    const msg = /already|registered|exists/i.test(errAuth?.message ?? '') ? 'Ya existe una cuenta con ese email.' : errAuth?.message;
    return NextResponse.json({ error: msg ?? 'No se pudo crear la cuenta' }, { status: 400 });
  }

  const { data: fila, error: errUsuario } = await admin.from('usuarios').insert({
    tenant_id: yo.tenant_id, auth_id: creado.user.id, nombre: d.nombre, rol: ROL_DB[d.rol], activo: true,
  }).select('id').single();
  if (errUsuario) {
    await admin.auth.admin.deleteUser(creado.user.id);
    return NextResponse.json({ error: errUsuario.message }, { status: 500 });
  }

  if (d.profesional_id && d.rol !== 'secretaria') {
    await admin.from('profesionales').update({ usuario_id: fila.id })
      .eq('id', d.profesional_id).eq('tenant_id', yo.tenant_id).is('usuario_id', null);
  }

  return NextResponse.json({ ok: true, usuario_id: fila.id }, { status: 201 });
}
