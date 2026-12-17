import { fechaLarga, fechaPY, horaPY, instantePY, sumarDias } from './tiempo';
import { renderPlantilla } from './whatsapp';
import { telefonoInternacional } from './whatsapp';

/**
 * Envío automático de recordatorios (lo llama /api/cron/recordatorios).
 *
 * - Toma los turnos activos que empiezan dentro de las próximas N horas
 *   (config_agenda.recordatorio_horas) y todavía no tienen recordatorio.
 * - modo 'diario': cubre hasta el final del día siguiente, para correr una
 *   vez por día (plan gratuito de Vercel).
 * - Si la API de WhatsApp Business está configurada, envía la plantilla
 *   aprobada; si no, deja el turno marcado como "pendiente de envío manual"
 *   para que secretaría lo mande con un toque desde la sección WhatsApp.
 */
export interface ResultadoCron { consultorios: number; enviados: number; pendientesManual: number; errores: number }

type Fetch = typeof fetch;

export async function procesarRecordatorios(
  sb: any, opts: { ahora?: Date; modo?: 'ventana' | 'diario'; token?: string; fetcher?: Fetch } = {},
): Promise<ResultadoCron> {
  const ahora = opts.ahora ?? new Date();
  const fetcher = opts.fetcher ?? fetch;
  const r: ResultadoCron = { consultorios: 0, enviados: 0, pendientesManual: 0, errores: 0 };

  const { data: configs, error } = await sb.from('config_agenda').select('*').eq('recordatorio_auto', true);
  if (error) throw error;

  for (const c of configs ?? []) {
    r.consultorios++;
    const limite = opts.modo === 'diario'
      ? instantePY(sumarDias(fechaPY(ahora), 2), '00:00')
      : new Date(ahora.getTime() + c.recordatorio_horas * 3600_000);

    const { data: turnos } = await sb.from('turnos')
      .select('id, inicio, tenant_id, pacientes(nombre, apellido, telefono), profesionales(nombre)')
      .eq('tenant_id', c.tenant_id)
      .in('estado', ['por_confirmar', 'confirmado'])
      .is('recordatorio_enviado_at', null)
      .gt('inicio', ahora.toISOString())
      .lte('inicio', limite.toISOString());

    const usarApi = !!(opts.token && c.whatsapp_phone_number_id && c.whatsapp_template_recordatorio);

    for (const t of turnos ?? []) {
      const tel = telefonoInternacional(t.pacientes?.telefono);
      const paciente = `${t.pacientes?.nombre ?? ''} ${t.pacientes?.apellido ?? ''}`.trim();

      if (usarApi && tel) {
        const cuerpo = {
          messaging_product: 'whatsapp', to: tel, type: 'template',
          template: {
            name: c.whatsapp_template_recordatorio, language: { code: c.whatsapp_template_idioma || 'es' },
            components: [{
              type: 'body',
              parameters: [
                paciente.split(' ')[0] || paciente, t.profesionales?.nombre ?? '', fechaLarga(fechaPY(new Date(t.inicio))), horaPY(t.inicio),
              ].map(text => ({ type: 'text', text })),
            }],
          },
        };
        try {
          const res = await fetcher(`https://graph.facebook.com/v21.0/${c.whatsapp_phone_number_id}/messages`, {
            method: 'POST', headers: { Authorization: `Bearer ${opts.token}`, 'Content-Type': 'application/json' }, body: JSON.stringify(cuerpo),
          });
          if (!res.ok) throw new Error(`HTTP ${res.status}: ${(await res.text()).slice(0, 180)}`);
          await sb.from('turnos').update({ recordatorio_enviado_at: new Date().toISOString() }).eq('id', t.id);
          await sb.from('recordatorios_log').insert({ tenant_id: t.tenant_id, turno_id: t.id, tipo: 'recordatorio', canal: 'automatico', estado: 'enviado' });
          r.enviados++;
        } catch (e: any) {
          await sb.from('recordatorios_log').insert({ tenant_id: t.tenant_id, turno_id: t.id, tipo: 'recordatorio', canal: 'automatico', estado: 'error', detalle: String(e?.message ?? e).slice(0, 300) });
          r.errores++;
        }
        continue;
      }

      // sin API: marcar una sola vez como pendiente de envío manual
      const { data: ya } = await sb.from('recordatorios_log').select('id').eq('turno_id', t.id).eq('estado', 'pendiente_manual').limit(1);
      if (!ya?.length) {
        await sb.from('recordatorios_log').insert({
          tenant_id: t.tenant_id, turno_id: t.id, tipo: 'recordatorio', canal: 'automatico', estado: 'pendiente_manual',
          detalle: tel ? renderPlantilla(c.plantilla_recordatorio, { paciente, profesional: t.profesionales?.nombre ?? '', inicio: t.inicio, clinica: c.nombre_clinica, direccion: c.direccion }) : 'Sin celular válido',
        });
        r.pendientesManual++;
      }
    }
  }
  return r;
}
