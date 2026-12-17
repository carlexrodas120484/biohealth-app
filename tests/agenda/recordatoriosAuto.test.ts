import { describe, expect, it, vi } from 'vitest';
import { procesarRecordatorios } from '@/lib/agenda/recordatoriosAuto';

/** Supabase falso: registra filtros e inserts, devuelve datos por tabla */
function fakeSb(datos: { configs: any[]; turnos: any[]; logsPendientes?: any[] }) {
  const inserts: { tabla: string; fila: any }[] = [];
  const updates: { tabla: string; cambios: any }[] = [];
  const filtros: Record<string, any[]> = {};
  const from = (tabla: string) => {
    const f: any[] = [];
    filtros[tabla] = f;
    const b: any = {
      select: () => b,
      eq: (...a: any[]) => (f.push(['eq', ...a]), b),
      in: (...a: any[]) => (f.push(['in', ...a]), b),
      is: (...a: any[]) => (f.push(['is', ...a]), b),
      gt: (...a: any[]) => (f.push(['gt', ...a]), b),
      lte: (...a: any[]) => (f.push(['lte', ...a]), b),
      limit: () => b,
      insert: (fila: any) => (inserts.push({ tabla, fila }), Promise.resolve({ error: null })),
      update: (cambios: any) => (updates.push({ tabla, cambios }), { eq: () => Promise.resolve({ error: null }) }),
      then: (ok: any) => {
        const data = tabla === 'config_agenda' ? datos.configs : tabla === 'turnos' ? datos.turnos : datos.logsPendientes ?? [];
        return Promise.resolve({ data, error: null }).then(ok);
      },
    };
    return b;
  };
  return { sb: { from }, inserts, updates, filtros };
}

const CONFIG = {
  tenant_id: 't1', recordatorio_auto: true, recordatorio_horas: 24, nombre_clinica: 'BioHealth', direccion: 'Ayolas',
  plantilla_recordatorio: 'Hola {paciente}, turno con {profesional} el {fecha} a las {hora}.',
  whatsapp_phone_number_id: null, whatsapp_template_recordatorio: null, whatsapp_template_idioma: 'es',
};
const TURNO = {
  id: 'turno1', tenant_id: 't1', inicio: '2026-12-22T11:00:00Z',
  pacientes: { nombre: 'Ana', apellido: 'Benítez', telefono: '0981 111 222' }, profesionales: { nombre: 'Dr. Carlos Rodas' },
};
const AHORA = new Date('2026-12-21T12:00:00Z'); // 09:00 en Asunción

describe('recordatorios automáticos', () => {
  it('sin API de WhatsApp deja el turno pendiente de envío manual, una sola vez', async () => {
    const f = fakeSb({ configs: [CONFIG], turnos: [TURNO] });
    const r = await procesarRecordatorios(f.sb, { ahora: AHORA });
    expect(r).toEqual({ consultorios: 1, enviados: 0, pendientesManual: 1, errores: 0 });
    expect(f.inserts[0].fila).toMatchObject({ turno_id: 'turno1', estado: 'pendiente_manual', canal: 'automatico' });
    expect(f.inserts[0].fila.detalle).toBe('Hola Ana, turno con Dr. Carlos Rodas el Martes 22 de diciembre a las 08:00.');
    // ventana de 24 h
    expect(f.filtros.turnos).toContainEqual(['lte', 'inicio', '2026-12-22T12:00:00.000Z']);

    const f2 = fakeSb({ configs: [CONFIG], turnos: [TURNO], logsPendientes: [{ id: 'ya' }] });
    const r2 = await procesarRecordatorios(f2.sb, { ahora: AHORA });
    expect(r2.pendientesManual).toBe(0);
    expect(f2.inserts).toHaveLength(0);
  });

  it('modo diario cubre hasta el fin de mañana en Asunción', async () => {
    const f = fakeSb({ configs: [CONFIG], turnos: [] });
    await procesarRecordatorios(f.sb, { ahora: AHORA, modo: 'diario' });
    expect(f.filtros.turnos).toContainEqual(['lte', 'inicio', '2026-12-23T03:00:00.000Z']);
  });

  it('con API envía la plantilla aprobada y marca el turno', async () => {
    const f = fakeSb({ configs: [{ ...CONFIG, whatsapp_phone_number_id: '123', whatsapp_template_recordatorio: 'recordatorio_turno' }], turnos: [TURNO] });
    const fetcher = vi.fn().mockResolvedValue({ ok: true, text: async () => '' });
    const r = await procesarRecordatorios(f.sb, { ahora: AHORA, token: 'tok', fetcher: fetcher as any });
    expect(r.enviados).toBe(1);
    const [url, init] = fetcher.mock.calls[0];
    expect(url).toBe('https://graph.facebook.com/v21.0/123/messages');
    const body = JSON.parse(init.body);
    expect(body.to).toBe('595981111222');
    expect(body.template.components[0].parameters.map((p: any) => p.text)).toEqual(['Ana', 'Dr. Carlos Rodas', 'Martes 22 de diciembre', '08:00']);
    expect(f.updates[0].cambios).toHaveProperty('recordatorio_enviado_at');
    expect(f.inserts[0].fila).toMatchObject({ estado: 'enviado', canal: 'automatico' });
  });

  it('registra el error si Meta rechaza el envío', async () => {
    const f = fakeSb({ configs: [{ ...CONFIG, whatsapp_phone_number_id: '123', whatsapp_template_recordatorio: 'x' }], turnos: [TURNO] });
    const fetcher = vi.fn().mockResolvedValue({ ok: false, status: 400, text: async () => 'template not found' });
    const r = await procesarRecordatorios(f.sb, { ahora: AHORA, token: 'tok', fetcher: fetcher as any });
    expect(r.errores).toBe(1);
    expect(f.updates).toHaveLength(0);
    expect(f.inserts[0].fila).toMatchObject({ estado: 'error' });
    expect(f.inserts[0].fila.detalle).toContain('template not found');
  });
});
