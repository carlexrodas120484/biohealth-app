import { NextRequest, NextResponse } from 'next/server';
import { createServiceClient } from '@/lib/supabase/server';
import { procesarRecordatorios } from '@/lib/agenda/recordatoriosAuto';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/**
 * Recordatorios automáticos. Lo llama Vercel Cron (vercel.json) o
 * Supabase pg_cron. Protegido con CRON_SECRET: Vercel envía
 * `Authorization: Bearer <CRON_SECRET>` automáticamente.
 *   ?modo=diario  → cubre hasta el final de mañana (1 corrida por día)
 *   sin modo      → próximas N horas configuradas (corrida cada hora)
 */
export async function GET(req: NextRequest) {
  const secreto = process.env.CRON_SECRET;
  if (!secreto || req.headers.get('authorization') !== `Bearer ${secreto}`) {
    return NextResponse.json({ error: 'No autorizado' }, { status: 401 });
  }
  const modo = req.nextUrl.searchParams.get('modo') === 'diario' ? 'diario' : 'ventana';
  try {
    const r = await procesarRecordatorios(createServiceClient(), { modo, token: process.env.WHATSAPP_TOKEN });
    return NextResponse.json({ ok: true, modo, ...r });
  } catch (e: any) {
    return NextResponse.json({ ok: false, error: e?.message ?? String(e) }, { status: 500 });
  }
}
