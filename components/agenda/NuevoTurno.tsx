'use client';

import { useMemo, useState } from 'react';
import { db } from '@/lib/agenda/db';
import { gs, leerGs, mensajeError, nombrePaciente } from '@/lib/agenda/formato';
import { fechaLarga } from '@/lib/agenda/tiempo';
import type { EstadoTurno, PacienteMini, Profesional, Servicio } from '@/lib/agenda/tipos';
import { useSesion } from './SesionContext';
import { BuscadorPaciente } from './BuscadorPaciente';
import { Aviso, Segmentado } from './ui';

/**
 * Formulario rápido: buscar o registrar al paciente y asignar el turno.
 * Se abre al tocar un horario libre en la agenda.
 */
export function NuevoTurno({
  fecha, hora, inicioISO, profesional, servicios, pacienteInicial, onCreado, onCancelar,
}: {
  fecha: string; hora: string; inicioISO: string; profesional: Profesional; servicios: Servicio[];
  pacienteInicial?: PacienteMini | null; onCreado: () => void; onCancelar: () => void;
}) {
  const sesion = useSesion();
  const [paciente, setPaciente] = useState<PacienteMini | null>(pacienteInicial ?? null);
  const [modoNuevo, setModoNuevo] = useState(false);
  const [nuevo, setNuevo] = useState({ nombre: '', apellido: '', sexo: 'femenino', documento: '', telefono: '' });
  const [motivo, setMotivo] = useState('');
  const serviciosProf = useMemo(
    () => servicios
      .filter(s => s.activo && (!s.profesional_id || s.profesional_id === profesional.id))
      .sort((a, b) => Number(!!b.profesional_id) - Number(!!a.profesional_id) || a.precio - b.precio || a.nombre.localeCompare(b.nombre)),
    [servicios, profesional.id],
  );
  // si el profesional tiene una consulta propia cargada como servicio, se preselecciona
  const servicioInicial = serviciosProf.find(s => s.profesional_id === profesional.id && /^consulta/i.test(s.nombre)) ?? null;
  const [servicioId, setServicioId] = useState(servicioInicial?.id ?? '');
  const [estado, setEstado] = useState<EstadoTurno>('por_confirmar');
  const [error, setError] = useState<string | null>(null);
  const [guardando, setGuardando] = useState(false);

  const servicio = serviciosProf.find(s => s.id === servicioId);
  const duracion = servicio ? servicio.duracion_min : profesional.duracion_min;
  const [precioTexto, setPrecioTexto] = useState(String(servicioInicial ? servicioInicial.precio : profesional.precio_consulta));
  const precio = leerGs(precioTexto);
  const precioLista = servicio ? servicio.precio : profesional.precio_consulta;
  const staff = sesion.rol !== 'profesional';

  /** Al elegir el servicio se carga su precio (se puede ajustar a mano) */
  function elegirServicio(id: string) {
    setServicioId(id);
    const s = serviciosProf.find(x => x.id === id);
    setPrecioTexto(String(s ? s.precio : profesional.precio_consulta));
  }

  function textoBusqueda(q: string) {
    // si no encuentra, precarga el formulario de paciente nuevo con lo escrito
    if (/^\d[\d\s-]{5,}$/.test(q.trim())) {
      const d = q.replace(/\D/g, '');
      setNuevo(n => (d.startsWith('09') || d.startsWith('5959') ? { ...n, telefono: q.trim() } : { ...n, documento: d }));
    } else if (q.trim()) {
      const [nom, ...ap] = q.trim().split(/\s+/);
      setNuevo(n => ({ ...n, nombre: nom.charAt(0).toUpperCase() + nom.slice(1), apellido: ap.join(' ') }));
    }
  }

  async function guardar(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setGuardando(true);
    const s = db();
    try {
      let pac = paciente;
      if (!pac) {
        if (!nuevo.nombre.trim() || !nuevo.apellido.trim()) throw new Error('Completá nombre y apellido del paciente.');
        if (!nuevo.telefono.trim()) throw new Error('Cargá el celular para poder enviar la confirmación por WhatsApp.');
        const { data, error } = await s.from('pacientes').insert({
          tenant_id: sesion.tenantId,
          nombre: nuevo.nombre.trim(),
          apellido: nuevo.apellido.trim(),
          sexo: nuevo.sexo,
          documento: nuevo.documento.trim() || null,
          telefono: nuevo.telefono.trim(),
        }).select('id, nombre, apellido, documento, telefono').single();
        if (error) throw error;
        pac = data as PacienteMini;
        setPaciente(pac);
        setModoNuevo(false);
      }
      const { error } = await s.from('turnos').insert({
        tenant_id: sesion.tenantId,
        profesional_id: profesional.id,
        paciente_id: pac.id,
        servicio_id: servicioId || null,
        inicio: inicioISO,
        estado,
        motivo: motivo.trim() || null,
        // el precio final queda guardado en el turno; la base lo valida por rol
        precio: staff ? precio : null,
      });
      if (error) throw error;
      onCreado();
    } catch (err: any) {
      setError(err?.code ? mensajeError(err) : err?.message ?? 'No se pudo guardar.');
    } finally {
      setGuardando(false);
    }
  }

  return (
    <form onSubmit={guardar} className="space-y-4">
      <div className="flex items-center gap-3 rounded-xl bg-crema px-3.5 py-3">
        <span className="h-9 w-1 rounded-full" style={{ background: profesional.color }} />
        <div className="min-w-0 flex-1">
          <p className="text-[14px] font-medium text-grafito-deep">{profesional.nombre}</p>
          <p className="text-[12px] text-grafito-soft">{fechaLarga(fecha)} · {hora} · {duracion} min</p>
        </div>
        <p className="text-[13px] font-medium text-grafito">{gs(precio)}</p>
      </div>

      <div>
        <span className="etiqueta">Paciente</span>
        {paciente ? (
          <div className="flex items-center justify-between rounded-xl border border-oro/30 bg-oro-wash px-3.5 py-3">
            <div>
              <p className="text-[14px] font-medium text-grafito-deep">{nombrePaciente(paciente)}</p>
              <p className="text-[12px] text-grafito-soft">{[paciente.documento && `CI ${paciente.documento}`, paciente.telefono].filter(Boolean).join(' · ')}</p>
            </div>
            <button type="button" onClick={() => setPaciente(null)} className="text-[12.5px] text-grafito-mid underline">Cambiar</button>
          </div>
        ) : modoNuevo ? (
          <div className="space-y-3 rounded-xl border border-linea p-3.5">
            <div className="grid grid-cols-2 gap-2.5">
              <input className="campo" placeholder="Nombre *" value={nuevo.nombre} onChange={e => setNuevo({ ...nuevo, nombre: e.target.value })} autoFocus />
              <input className="campo" placeholder="Apellido *" value={nuevo.apellido} onChange={e => setNuevo({ ...nuevo, apellido: e.target.value })} />
              <input className="campo" placeholder="Cédula" inputMode="numeric" value={nuevo.documento} onChange={e => setNuevo({ ...nuevo, documento: e.target.value })} />
              <input className="campo" placeholder="Celular *" inputMode="tel" value={nuevo.telefono} onChange={e => setNuevo({ ...nuevo, telefono: e.target.value })} />
            </div>
            <Segmentado
              opciones={[{ valor: 'femenino', label: 'Femenino' }, { valor: 'masculino', label: 'Masculino' }]}
              valor={nuevo.sexo} onCambio={v => setNuevo({ ...nuevo, sexo: v })}
            />
            <button type="button" onClick={() => setModoNuevo(false)} className="text-[12.5px] text-grafito-mid underline">← Volver a buscar</button>
          </div>
        ) : (
          <div className="space-y-2">
            <BuscadorPaciente onElegir={setPaciente} autoFocus onTexto={textoBusqueda} />
            <button type="button" onClick={() => setModoNuevo(true)} className="w-full rounded-xl border border-dashed border-oro/50 py-2.5 text-[13px] font-medium text-oro hover:bg-oro-wash">
              + Paciente nuevo
            </button>
          </div>
        )}
      </div>

      {serviciosProf.length > 0 && (
        <label className="block">
          <span className="etiqueta">Servicio</span>
          <select className="campo" value={servicioId} onChange={e => elegirServicio(e.target.value)}>
            {serviciosProf.map(s => (
              <option key={s.id} value={s.id}>{s.nombre} · {gs(s.precio)} · {s.duracion_min} min</option>
            ))}
            <option value="">Consulta general · {gs(profesional.precio_consulta)} · {profesional.duracion_min} min</option>
          </select>
        </label>
      )}

      <div className="grid grid-cols-[1fr_auto] gap-2.5">
        <label className="block">
          <span className="etiqueta">Precio (Gs.){precio !== precioLista ? ' · ajuste excepcional' : ''}</span>
          <input className={`campo font-medium ${precio !== precioLista ? 'border-oro bg-oro-wash' : ''}`} inputMode="numeric"
            value={precio ? precio.toLocaleString('es-PY') : precioTexto === '' ? '' : '0'} readOnly={!staff}
            onChange={e => setPrecioTexto(e.target.value)} placeholder="0" />
        </label>
        <div className="block">
          <span className="etiqueta">Duración</span>
          <p className="rounded-lg border border-linea bg-crema px-3 py-2.5 text-grafito-mid">{duracion} min</p>
        </div>
      </div>
      {precio !== precioLista && (
        <p className="-mt-2 text-[11.5px] text-grafito-soft">
          Precio del servicio: {gs(precioLista)}. El turno guarda {gs(precio)} como precio final.{' '}
          <button type="button" className="underline" onClick={() => setPrecioTexto(String(precioLista))}>Volver al precio del servicio</button>
        </p>
      )}
      {duracion > 30 && <p className="-mt-2 text-[11.5px] text-grafito-soft">Ocupa {Math.ceil(duracion / 30)} horarios de 30 min en la agenda.</p>}

      <label className="block">
        <span className="etiqueta">Motivo</span>
        <input className="campo" placeholder="Ej. control, primera consulta…" value={motivo} onChange={e => setMotivo(e.target.value)} />
      </label>

      <div>
        <span className="etiqueta">Estado inicial</span>
        <Segmentado
          opciones={[{ valor: 'por_confirmar', label: 'Por confirmar' }, { valor: 'confirmado', label: 'Confirmado' }]}
          valor={estado as 'por_confirmar' | 'confirmado'} onCambio={setEstado}
        />
      </div>

      {error && <Aviso>{error}</Aviso>}

      <div className="flex gap-2.5 pt-1">
        <button type="button" onClick={onCancelar} className="btn-borde flex-1">Cancelar</button>
        <button type="submit" disabled={guardando || (!paciente && !modoNuevo)} className="btn-primario flex-[2]">
          {guardando ? 'Guardando…' : 'Guardar turno'}
        </button>
      </div>
    </form>
  );
}
