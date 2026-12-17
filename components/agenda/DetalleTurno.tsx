'use client';

import Link from 'next/link';
import { useState } from 'react';
import { cambiarEstado, enviarWhatsApp, registrarPago } from '@/lib/agenda/acciones';
import { db } from '@/lib/agenda/db';
import { gs, leerGs, mensajeError, METODOS, nombrePaciente } from '@/lib/agenda/formato';
import { fechaLarga, fechaPY, horaPY, instantePY } from '@/lib/agenda/tiempo';
import { saldoTurno, type ConfigAgenda, type EstadoTurno, type MetodoPago, type Profesional, type Turno } from '@/lib/agenda/tipos';
import { useSesion } from './SesionContext';
import { Aviso, BadgeEstado, Segmentado } from './ui';
import { IconoWhatsApp } from './Iconos';

const ACCIONES: { estado: EstadoTurno; label: string }[] = [
  { estado: 'confirmado', label: 'Confirmado' },
  { estado: 'en_espera', label: 'En sala de espera' },
  { estado: 'atendido', label: 'Atendido' },
  { estado: 'ausente', label: 'Ausente' },
  { estado: 'por_confirmar', label: 'Por confirmar' },
];

/** Ficha rápida de un turno: estado, WhatsApp, cobro, reprogramación */
export function DetalleTurno({
  turno, profesional, config, onCambio, onCerrar,
}: { turno: Turno; profesional?: Profesional; config: ConfigAgenda | null; onCambio: () => void; onCerrar: () => void }) {
  const sesion = useSesion();
  const staff = sesion.rol !== 'profesional';
  const [error, setError] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const { pagado, senas, saldo } = saldoTurno(turno);
  const liquidado = (turno.pagos ?? []).some(p => !p.anulado && p.liquidacion_id);
  const [editPrecio, setEditPrecio] = useState(false);
  const [nuevoPrecio, setNuevoPrecio] = useState(String(turno.precio));
  const [cobro, setCobro] = useState({ monto: saldo ? String(saldo) : '', metodo: 'efectivo' as MetodoPago, tipo: (pagado === 0 && turno.estado !== 'atendido' ? 'sena' : 'pago') as 'sena' | 'pago', referencia: '' });
  const [mostrarCobro, setMostrarCobro] = useState(false);
  const [reprogramar, setReprogramar] = useState(false);
  const [nuevaFecha, setNuevaFecha] = useState(fechaPY(new Date(turno.inicio)));
  const [nuevaHora, setNuevaHora] = useState(horaPY(turno.inicio));
  const cerrado = turno.estado === 'cancelado';

  async function ejecutar(fn: () => PromiseLike<{ error: any }>, msg: string, cerrar = false) {
    setOcupado(true); setError(null); setOk(null);
    const { error } = await fn();
    setOcupado(false);
    if (error) { setError(mensajeError(error)); return false; }
    setOk(msg);
    onCambio();
    if (cerrar) onCerrar();
    return true;
  }

  function wa(tipo: 'confirmacion' | 'recordatorio') {
    const r = enviarWhatsApp(tipo, turno, profesional, config);
    if (!r.ok) { setError('El paciente no tiene un celular válido cargado.'); return; }
    r.promesa.then(onCambio);
  }

  async function cobrar(e?: React.FormEvent, marcarAtendido = false) {
    e?.preventDefault();
    const monto = leerGs(cobro.monto);
    if (monto <= 0) { setError('Ingresá el monto cobrado.'); return; }
    const hecho = await ejecutar(
      () => registrarPago({ turno_id: turno.id, paciente_id: turno.paciente_id, profesional_id: turno.profesional_id, monto, metodo: cobro.metodo, tipo: cobro.tipo, referencia: cobro.referencia }),
      `Cobro de ${gs(monto)} registrado.`,
    );
    if (hecho && marcarAtendido && turno.estado !== 'atendido') await ejecutar(() => cambiarEstado(turno.id, 'atendido'), 'Atendido y cobrado.', true);
    if (hecho) setMostrarCobro(false);
  }

  return (
    <div className="space-y-4">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="text-[17px] font-medium text-grafito-deep">{nombrePaciente(turno.pacientes)}</p>
          <p className="text-[12.5px] text-grafito-soft">
            {[turno.pacientes?.documento && `CI ${turno.pacientes.documento}`, turno.pacientes?.telefono].filter(Boolean).join(' · ') || 'Sin datos de contacto'}
          </p>
        </div>
        <BadgeEstado estado={turno.estado} />
      </div>

      <div className="grid grid-cols-2 gap-2.5 text-[12.5px]">
        <div className="rounded-xl bg-crema px-3 py-2.5">
          <p className="text-grafito-soft">Turno</p>
          <p className="font-medium text-grafito-deep">{fechaLarga(fechaPY(new Date(turno.inicio)))}</p>
          <p className="text-grafito-mid">{horaPY(turno.inicio)} – {horaPY(turno.fin)}</p>
        </div>
        <div className="rounded-xl bg-crema px-3 py-2.5">
          <p className="text-grafito-soft">Profesional</p>
          <p className="font-medium text-grafito-deep">{profesional?.nombre ?? '—'}</p>
          <p className="truncate text-grafito-mid">{turno.motivo || profesional?.especialidad}</p>
        </div>
      </div>

      {/* Estado */}
      {!cerrado && (
        <div>
          <span className="etiqueta">Cambiar estado</span>
          <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
            {ACCIONES.map(a => (
              <button
                key={a.estado} disabled={ocupado || turno.estado === a.estado}
                onClick={() => ejecutar(() => cambiarEstado(turno.id, a.estado), `Marcado como ${a.label.toLowerCase()}.`)}
                className={`btn border text-[12.5px] ${turno.estado === a.estado ? 'border-grafito bg-grafito text-white disabled:opacity-100' : 'border-linea-fuerte bg-white text-grafito hover:bg-crema'}`}
              >
                {a.label}
              </button>
            ))}
          </div>
        </div>
      )}

      {/* WhatsApp */}
      {!cerrado && (
        <div className="grid grid-cols-2 gap-2">
          <button onClick={() => wa('confirmacion')} className="btn-wa text-[12.5px]">
            <IconoWhatsApp className="h-4 w-4" /> Confirmación
          </button>
          <button onClick={() => wa('recordatorio')} className="btn border border-[#1F9D57]/40 bg-white text-[12.5px] text-[#1F7A47] hover:bg-[#1F9D57]/5">
            <IconoWhatsApp className="h-4 w-4" /> Recordatorio
          </button>
          <p className="col-span-2 -mt-0.5 text-[11px] text-grafito-soft">
            {turno.confirmacion_enviada_at ? `Confirmación enviada ${horaPY(turno.confirmacion_enviada_at)} del ${fechaPY(new Date(turno.confirmacion_enviada_at)).split('-').reverse().join('/')}. ` : ''}
            {turno.recordatorio_enviado_at ? `Recordatorio enviado ${horaPY(turno.recordatorio_enviado_at)} del ${fechaPY(new Date(turno.recordatorio_enviado_at)).split('-').reverse().join('/')}.` : ''}
          </p>
        </div>
      )}

      {/* Cobro */}
      <div className="rounded-xl border border-linea p-3.5">
        <div className="grid grid-cols-2 gap-2 text-[12px] sm:grid-cols-4">
          <div>
            <p className="text-grafito-soft">Precio</p>
            <p className="text-[13.5px] font-medium text-grafito-deep">{gs(turno.precio)}</p>
          </div>
          <div><p className="text-grafito-soft">Seña</p><p className="text-[13.5px] text-grafito-deep">{gs(senas)}</p></div>
          <div><p className="text-grafito-soft">Pagado</p><p className="text-[13.5px] text-grafito-deep">{gs(pagado)}</p></div>
          <div>
            <p className="text-grafito-soft">Saldo</p>
            <p className={`text-[13.5px] font-medium ${saldo > 0 ? 'text-estado-pendiente' : 'text-estado-confirmado'}`}>{gs(saldo)}</p>
          </div>
        </div>
        {turno.precio_lista != null && Number(turno.precio_lista) !== Number(turno.precio) && (
          <p className="mt-1.5 text-[11px] text-grafito-soft">Ajuste excepcional · precio del servicio al agendar: {gs(turno.precio_lista)}</p>
        )}
        {(turno.pagos ?? []).filter(p => !p.anulado).length > 0 && (
          <div className="mt-2 space-y-0.5 border-t border-linea pt-2 text-[11.5px] text-grafito-mid">
            {(turno.pagos ?? []).filter(p => !p.anulado).map(p => (
              <p key={p.id} className="flex justify-between"><span>{p.tipo === 'sena' ? 'Seña' : 'Pago'} · {METODOS[p.metodo]}{p.liquidacion_id ? ' · liquidado' : ''}</span><span>{gs(p.monto)}</span></p>
            ))}
          </div>
        )}
        {staff && !mostrarCobro && !editPrecio && (
          <div className="mt-3 flex gap-2">
            {saldo > 0 && !cerrado && <button onClick={() => { setCobro(c => ({ ...c, monto: String(saldo), tipo: pagado === 0 && turno.estado !== 'atendido' ? 'sena' : 'pago' })); setMostrarCobro(true); }} className="btn-oro flex-1 py-2 text-[12.5px]">Cobrar</button>}
            {!cerrado && !liquidado && (
              <button onClick={() => { setNuevoPrecio(String(turno.precio)); setEditPrecio(true); }} className="btn-borde flex-1 py-2 text-[12.5px]">Ajustar precio</button>
            )}
          </div>
        )}
        {staff && editPrecio && (
          <div className="mt-3 space-y-2 border-t border-linea pt-3">
            <span className="etiqueta">Precio final de este turno (Gs.)</span>
            <input className="campo text-[17px] font-medium" inputMode="numeric" autoFocus
              value={leerGs(nuevoPrecio).toLocaleString('es-PY')} onChange={e => setNuevoPrecio(e.target.value)} />
            <p className="text-[11px] text-grafito-soft">Sólo cambia este turno. El precio del servicio y los demás turnos no se modifican; queda registrado en auditoría.</p>
            <div className="flex gap-2">
              <button onClick={() => setEditPrecio(false)} className="btn-borde flex-1">Cancelar</button>
              <button disabled={ocupado} className="btn-primario flex-1"
                onClick={async () => { if (await ejecutar(() => db().from('turnos').update({ precio: leerGs(nuevoPrecio) }).eq('id', turno.id), 'Precio del turno actualizado.')) setEditPrecio(false); }}>
                Guardar precio
              </button>
            </div>
          </div>
        )}
        {staff && mostrarCobro && (
          <form onSubmit={cobrar} className="mt-3 space-y-2.5 border-t border-linea pt-3">
            <Segmentado opciones={[{ valor: 'sena', label: 'Seña' }, { valor: 'pago', label: 'Pago' }]} valor={cobro.tipo} onCambio={v => setCobro({ ...cobro, tipo: v })} />
            <input className="campo text-[17px] font-medium" inputMode="numeric" placeholder="Monto en Gs."
              value={cobro.monto ? leerGs(cobro.monto).toLocaleString('es-PY') : ''} onChange={e => setCobro({ ...cobro, monto: e.target.value })} />
            <div className="grid grid-cols-2 gap-1.5 sm:grid-cols-4">
              {(Object.keys(METODOS) as MetodoPago[]).map(m => (
                <button type="button" key={m} onClick={() => setCobro({ ...cobro, metodo: m })}
                  className={`rounded-lg border py-2 text-[12px] ${cobro.metodo === m ? 'border-grafito bg-grafito text-white' : 'border-linea-fuerte bg-white text-grafito'}`}>
                  {METODOS[m]}
                </button>
              ))}
            </div>
            {cobro.metodo !== 'efectivo' && (
              <input className="campo" placeholder="Referencia / N° de comprobante (opcional)" value={cobro.referencia} onChange={e => setCobro({ ...cobro, referencia: e.target.value })} />
            )}
            <div className="flex gap-2">
              <button type="button" onClick={() => setMostrarCobro(false)} className="btn-borde flex-1">Cancelar</button>
              <button type="submit" disabled={ocupado} className="btn-primario flex-1">Registrar</button>
            </div>
            {turno.estado !== 'atendido' && cobro.tipo === 'pago' && (
              <button type="button" disabled={ocupado} onClick={() => cobrar(undefined, true)} className="btn-oro w-full">Atendido y cobrado</button>
            )}
          </form>
        )}
      </div>

      {/* Reprogramar */}
      {!cerrado && turno.estado !== 'atendido' && (
        reprogramar ? (
          <div className="space-y-2.5 rounded-xl border border-linea p-3.5">
            <span className="etiqueta">Nueva fecha y hora</span>
            <div className="grid grid-cols-2 gap-2">
              <input type="date" className="campo" value={nuevaFecha} onChange={e => setNuevaFecha(e.target.value)} />
              <input type="time" step={1800} className="campo" value={nuevaHora} onChange={e => setNuevaHora(e.target.value)} />
            </div>
            <div className="flex gap-2">
              <button onClick={() => setReprogramar(false)} className="btn-borde flex-1">Volver</button>
              <button disabled={ocupado} className="btn-primario flex-1"
                onClick={() => ejecutar(() => db().from('turnos').update({ inicio: instantePY(nuevaFecha, nuevaHora).toISOString(), estado: 'por_confirmar', confirmacion_enviada_at: null, recordatorio_enviado_at: null }).eq('id', turno.id), 'Turno reprogramado.', true)}>
                Reprogramar
              </button>
            </div>
          </div>
        ) : null
      )}

      {error && <Aviso>{error}</Aviso>}
      {ok && <Aviso tipo="ok">{ok}</Aviso>}

      <div className="flex flex-wrap gap-2 border-t border-linea pt-3.5">
        <Link href={`/pacientes/ficha/${turno.paciente_id}`} className="btn-borde flex-1">Ver ficha</Link>
        {!cerrado && turno.estado !== 'atendido' && !reprogramar && (
          <button onClick={() => setReprogramar(true)} className="btn-borde flex-1">Reprogramar</button>
        )}
        {!cerrado && turno.estado !== 'atendido' && (
          <button
            disabled={ocupado}
            onClick={() => { if (confirm('¿Cancelar este turno? El horario quedará libre.')) ejecutar(() => cambiarEstado(turno.id, 'cancelado'), 'Turno cancelado.', true); }}
            className="btn flex-1 border border-estado-cancelado/30 bg-white text-estado-cancelado hover:bg-estado-cancelado-bg"
          >
            Cancelar turno
          </button>
        )}
        <button onClick={onCerrar} className="btn-primario flex-1">Cerrar</button>
      </div>
    </div>
  );
}
