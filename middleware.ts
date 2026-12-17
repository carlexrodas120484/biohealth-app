import { createServerClient, type CookieOptions } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';

export async function middleware(request: NextRequest) {
  let response = NextResponse.next({ request });

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: {
        getAll: () => request.cookies.getAll(),
        setAll: (cookiesToSet: { name: string; value: string; options: CookieOptions }[]) => {
          cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
          response = NextResponse.next({ request });
          cookiesToSet.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
        },
      },
    }
  );

  const { data: { user } } = await supabase.auth.getUser();

  const path = request.nextUrl.pathname;
  const rutaProtegida = !path.startsWith('/login');
  if (!user && rutaProtegida) {
    if (path.startsWith('/api/')) return NextResponse.json({ error: 'No autenticado' }, { status: 401 });
    const url = request.nextUrl.clone();
    url.pathname = '/login';
    return NextResponse.redirect(url);
  }

  // Secretaría (rol `recepcion`) usa la agenda, pacientes y cobros, pero no
  // el módulo clínico (historia, diagnóstico, formulación, biblioteca…).
  if (user && esRutaClinica(path)) {
    const { data: u } = await supabase.from('usuarios').select('rol').eq('auth_id', user.id).maybeSingle();
    if ((u as { rol?: string } | null)?.rol === 'recepcion') {
      if (path.startsWith('/api/')) return NextResponse.json({ error: 'Sin permiso' }, { status: 403 });
      const url = request.nextUrl.clone();
      url.pathname = '/inicio';
      url.search = '';
      return NextResponse.redirect(url);
    }
  }

  return response;
}

const UUID = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const RUTAS_CLINICAS = [
  /^\/(dashboard|biblioteca|casos-clinicos|admin)(\/|$)/,
  new RegExp(`^/pacientes/${UUID}/`),
  /^\/api\/(ipt|fase|formulas|admin)(\/|$)/,
  new RegExp(`^/api/pacientes/${UUID}/`),
];
function esRutaClinica(path: string) {
  return RUTAS_CLINICAS.some(r => r.test(path));
}

export const config = {
  matcher: [
    '/((?!_next/static|_next/image|favicon.ico|icon.png|icons/|manifest.webmanifest|sw.js|offline.html|api/documentos|api/cron).*)',
  ],
};
