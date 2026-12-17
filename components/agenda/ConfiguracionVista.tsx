'use client';

import { useCallback, useEffect, useState } from 'react';
import { useRouter, useSearchParams } from 'next/navigation';
import { db } from '@/lib/agenda/db';
import { cargarCatalogo, cargarJornadas, invalidarCatalogo, type Catalogo } from '@/lib/agenda/datos';
import { gs, leerGs, mensajeError } from '@/lib/agenda/formato';
import { DIAS, fechaCorta, fechaLarga, fechaPY, horaPY, sumarDias } from '@/lib/agenda/tiempo';
import { repartir, type ConfigAgenda, type Horario, type Jornada, type Profesional, type RolAgenda, type Servicio } from '@/lib/agenda/tipos';
import { useSesion } from './SesionContext';
import { Aviso, Cargando, Modal, Titulo } from './ui';

type Tab = 'profesionales' | 'jornadas' | 'servicios' | 'usuarios' | 'clinica' | 'auditoria';

export function ConfiguracionVista() {
  const sesion = useSesion();
  const admin = sesion.rol === 'admin';
  const router = useRouter();
  const params = useSearchParams();
  const tabs: { id: Tab; label: string }[] = admin
    ? [{ id: 'profesionales', label: 'Profesionales' }, { id: 'jornadas', label: 'Jornadas especiales' }, { id: 'servicios', label: 'Servicios' }, { id: 'usuarios', label: 'Usuarios' }, { id: 'clinica', label: 'Clínica y WhatsApp' }, { id: 'auditoria', label: 'Auditoría' }]
    : [{ id: 'jornadas', label: 'Jornadas especiales' }, { id: 'profesionales', label: 'Horarios' }];
  const pedido = params.get('tab') as Tab | null;
  const tab: Tab = tabs.some(t => t.id === pedido) ? pedido! : tabs[0].id;
  const [cat, setCat] = useState<Catalogo | null>(null);

  const recargar = useCallback(async () => { invalidarCatalogo(); setCat(await cargarCatalogo(true)); }, []);
  useEffect(() => { cargarCatalogo(true).then(setCat); }, []);

  return (
    <div>
      <Titulo titulo={admin ? 'Configuración' : 'Jornadas y horarios'} />
      <div className="scroll-x -mx-4 mb-5 flex gap-1.5 border-b border-linea px-4 md:mx-0 md:px-0">
        {tabs.map(t => (
          <button key={t.id} onClick={() => router.replace(`/configuracion?tab=${t.id}`, { scroll: false })}
            className={`shrink-0 border-b-2 px-3 pb-2.5 pt-1 text-[13.5px] ${tab === t.id ? 'border-oro font-medium text-grafito-deep' : 'border-transparent text-grafito-soft'}`}>
            {t.label}
          </button>
        ))}
      </div>
      {!cat ? <Cargando /> : (
        <>
          {tab === 'profesionales' && <TabProfesionales cat={cat} editable={admin} onCambio={recargar} />}
          {tab === 'jornadas' && <TabJornadas cat={cat} editable={sesion.rol !== 'profesional'} />}
          {tab === 'servicios' && admin && <TabServicios cat={cat} onCambio={recargar} />}
          {tab === 'usuarios' && admin && <TabUsuarios cat={cat} onCambio={recargar} />}
          {tab === 'clinica' && admin && cat.config && <TabClinica config={cat.config} onCambio={recargar} />}
          {tab === 'auditoria' && admin && <TabAuditoria cat={cat} />}
        </>
      )}
    </div>
  );
}

/* ============================ PROFESIONALES ============================ */

function TabProfesionales({ cat, editable, onCambio }: { cat: Catalogo; editable: boolean; onCambio: () => void }) {
  const [editando, setEditando] = useState<Profesional | 'nuevo' | null>(null);
  const horariosDe = (id: string) => cat.horarios.filter(h => h.profesional_id === id && h.activo);
  return (
    <div>
      {editable && <button onClick={() => setEditando('nuevo')} className="btn-primario mb-4">+ Nuevo profesional</button>}
      <div className="grid gap-3 md:grid-cols-2">
        {cat.profesionales.map(p => (
          <div key={p.id} className={`tarjeta p-4 ${p.activo ? '' : 'opacity-55'}`} style={{ boxShadow: `inset 4px 0 0 ${p.color}` }}>
            <div className="flex items-start justify-between gap-3">
              <div>
                <p className="text-[15px] font-medium text-grafito-deep">{p.nombre}{!p.activo && ' (inactivo)'}</p>
                <p className="text-[12.5px] text-grafito-soft">{p.especialidad}</p>
              </div>
              {editable && <button onClick={() => setEditando(p)} className="btn-borde py-1.5 text-[12.5px]">Editar</button>}
            </div>
            <p className="mt-2 text-[12px] text-grafito-mid">{gs(p.precio_consulta)} · {p.duracion_min} min · {Number(p.porcentaje_profesional)}% profesional</p>
            <div className="mt-2 space-y-0.5 text-[12px] text-grafito-soft">
              {horariosDe(p.id).length === 0 ? <p>Sin horario semanal (sólo jornadas especiales)</p> :
                DIAS.map((d, i) => {
                  const hs = horariosDe(p.id).filter(h => h.dia_semana === i + 1);
                  return hs.length ? <p key={d}><span className="inline-block w-20 text-grafito-mid">{d}</span>{hs.map(h => `${h.hora_inicio.slice(0, 5)}–${h.hora_fin.slice(0, 5)}`).join(' · ')}</p> : null;
                })}
            </div>
          </div>
        ))}
      </div>
      <Modal abierto={!!editando} onCerrar={() => setEditando(null)} titulo={editando === 'nuevo' ? 'Nuevo profesional' : 'Editar profesional'} ancho="md:max-w-2xl">
        {editando && (
          <EditorProfesional
            prof={editando === 'nuevo' ? null : editando}
            horarios={editando === 'nuevo' ? [] : cat.horarios.filter(h => h.profesional_id === editando.id)}
            orden={cat.profesionales.length + 1}
            onListo={() => { setEditando(null); onCambio(); }}
          />
        )}
      </Modal>
    </div>
  );
}

type FilaHorario = { dia_semana: number; hora_inicio: string; hora_fin: string };

function EditorProfesional({ prof, horarios, orden, onListo }: { prof: Profesional | null; horarios: Horario[]; orden: number; onListo: () => void }) {
  const [f, setF] = useState({
    nombre: prof?.nombre ?? '', especialidad: prof?.especialidad ?? '', telefono: prof?.telefono ?? '',
    color: prof?.color ?? '#B08D3F', precio: String(prof?.precio_consulta ?? 150000), duracion: String(prof?.duracion_min ?? 30),
    porcentaje: String(prof?.porcentaje_profesional ?? 70), activo: prof?.activo ?? true,
  });
  const [filas, setFilas] = useState<FilaHorario[]>(
    horarios.filter(h => h.activo).map(h => ({ dia_semana: h.dia_semana, hora_inicio: h.hora_inicio.slice(0, 5), hora_fin: h.hora_fin.slice(0, 5) })),
  );
  const [error, setError] = useState<string | null>(null);
  const [guardando, setGuardando] = useState(false);

  async function guardar(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    if (!f.nombre.trim()) { setError('El nombre es obligatorio.'); return; }
    const pct = Number(f.porcentaje.replace(',', '.'));
    if (!(pct >= 0 && pct <= 100)) { setError('El porcentaje debe estar entre 0 y 100.'); return; }
    if (filas.some(r => r.hora_fin <= r.hora_inicio)) { setError('En cada horario la hora de fin debe ser posterior a la de inicio.'); return; }
    setGuardando(true);
    const s = db();
    const datos = {
      nombre: f.nombre.trim(), especialidad: f.especialidad.trim(), telefono: f.telefono.trim() || null, color: f.color,
      precio_consulta: leerGs(f.precio), duracion_min: Number(f.duracion) || 30, porcentaje_profesional: pct, activo: f.activo,
    };
    let id = prof?.id;
    if (prof) {
      const { error } = await s.from('profesionales').update(datos).eq('id', prof.id);
      if (error) { setGuardando(false); setError(mensajeError(error)); return; }
    } else {
      const { data, error } = await s.from('profesionales').insert({ ...datos, orden }).select('id').single();
      if (error) { setGuardando(false); setError(mensajeError(error)); return; }
      id = data.id;
    }
    const del = await s.from('profesional_horarios').delete().eq('profesional_id', id);
    if (del.error) { setGuardando(false); setError(mensajeError(del.error)); return; }
    if (filas.length) {
      const ins = await s.from('profesional_horarios').insert(filas.map(r => ({ ...r, profesional_id: id })));
      if (ins.error) { setGuardando(false); setError(mensajeError(ins.error)); return; }
    }
    setGuardando(false);
    onListo();
  }

  return (
    <form onSubmit={guardar} className="space-y-4">
      <div className="grid gap-3 sm:grid-cols-2">
        <label><span className="etiqueta">Nombre (con título)</span><input className="campo" value={f.nombre} onChange={e => setF({ ...f, nombre: e.target.value })} placeholder="Dra. …" /></label>
        <label><span className="etiqueta">Especialidad</span><input className="campo" value={f.especialidad} onChange={e => setF({ ...f, especialidad: e.target.value })} /></label>
        <label><span className="etiqueta">Precio de consulta (Gs.)</span><input className="campo" inputMode="numeric" value={leerGs(f.precio).toLocaleString('es-PY')} onChange={e => setF({ ...f, precio: e.target.value })} /></label>
        <label><span className="etiqueta">Duración de consulta</span>
          <select className="campo" value={f.duracion} onChange={e => setF({ ...f, duracion: e.target.value })}>
            {[15, 20, 30, 40, 45, 60, 90, 120].map(m => <option key={m} value={m}>{m} minutos</option>)}
          </select>
        </label>
        <label><span className="etiqueta">% para el profesional</span><input className="campo" inputMode="decimal" value={f.porcentaje} onChange={e => setF({ ...f, porcentaje: e.target.value })} /></label>
        <label><span className="etiqueta">Celular (opcional)</span><input className="campo" inputMode="tel" value={f.telefono} onChange={e => setF({ ...f, telefono: e.target.value })} /></label>
        <label className="flex items-center gap-3"><input type="color" value={f.color} onChange={e => setF({ ...f, color: e.target.value })} className="h-10 w-14 rounded-lg border border-linea" /><span className="text-[13px] text-grafito-mid">Color en la agenda</span></label>
        <label className="flex items-center gap-2.5 text-[13.5px]"><input type="checkbox" checked={f.activo} onChange={e => setF({ ...f, activo: e.target.checked })} className="h-4 w-4 accent-[#B08D3F]" /> Activo (aparece en la agenda)</label>
      </div>
      <p className="text-[12px] text-grafito-soft">Con {f.porcentaje || 0}% un cobro de {gs(leerGs(f.precio))} deja {gs(Math.round(leerGs(f.precio) * (Number(f.porcentaje) || 0) / 100))} al profesional y {gs(leerGs(f.precio) - Math.round(leerGs(f.precio) * (Number(f.porcentaje) || 0) / 100))} a la clínica.</p>

      <div>
        <div className="mb-2 flex items-center justify-between">
          <span className="etiqueta mb-0">Horario semanal</span>
          <button type="button" onClick={() => setFilas([...filas, { dia_semana: 1, hora_inicio: '08:00', hora_fin: '12:00' }])} className="text-[12.5px] font-medium text-oro">+ Agregar horario</button>
        </div>
        {filas.length === 0 && <p className="rounded-xl bg-crema px-3 py-2.5 text-[12.5px] text-grafito-soft">Sin horario semanal. Podés cargarle jornadas especiales por fecha.</p>}
        <div className="space-y-2">
          {filas.map((r, i) => (
            <div key={i} className="grid grid-cols-[1.3fr_1fr_1fr_auto] items-center gap-2">
              <select className="campo" value={r.dia_semana} onChange={e => setFilas(filas.map((x, j) => j === i ? { ...x, dia_semana: Number(e.target.value) } : x))}>
                {DIAS.map((d, k) => <option key={d} value={k + 1}>{d}</option>)}
              </select>
              <input type="time" step={1800} className="campo" value={r.hora_inicio} onChange={e => setFilas(filas.map((x, j) => j === i ? { ...x, hora_inicio: e.target.value } : x))} />
              <input type="time" step={1800} className="campo" value={r.hora_fin} onChange={e => setFilas(filas.map((x, j) => j === i ? { ...x, hora_fin: e.target.value } : x))} />
              <button type="button" onClick={() => setFilas(filas.filter((_, j) => j !== i))} className="rounded-lg px-2 py-2 text-grafito-soft hover:text-estado-cancelado" aria-label="Quitar">✕</button>
            </div>
          ))}
        </div>
      </div>
      {error && <Aviso>{error}</Aviso>}
      <button disabled={guardando} className="btn-primario w-full py-3">{guardando ? 'Guardando…' : 'Guardar'}</button>
    </form>
  );
}

/* ============================ JORNADAS ============================ */

function TabJornadas({ cat, editable }: { cat: Catalogo; editable: boolean }) {
  const hoy = fechaPY();
  const [lista, setLista] = useState<Jornada[] | null>(null);
  const [f, setF] = useState({ profesional_id: cat.profesionales.find(p => p.activo)?.id ?? '', fecha: sumarDias(hoy, 7), hora_inicio: '08:00', hora_fin: '12:00', nota: '' });
  const [error, setError] = useState<string | null>(null);

  const cargar = useCallback(async () => setLista(await cargarJornadas(hoy, sumarDias(hoy, 365))), [hoy]);
  useEffect(() => { cargar(); }, [cargar]);

  async function agregar(e: React.FormEvent) {
    e.preventDefault(); setError(null);
    if (f.hora_fin <= f.hora_inicio) { setError('La hora de fin debe ser posterior a la de inicio.'); return; }
    const { error } = await db().from('profesional_jornadas').insert({ ...f, nota: f.nota.trim() || null });
    if (error) setError(mensajeError(error)); else { setF({ ...f, nota: '' }); cargar(); }
  }
  async function quitar(j: Jornada) {
    if (!confirm('¿Quitar esta jornada? Los turnos ya agendados no se borran.')) return;
    await db().from('profesional_jornadas').delete().eq('id', j.id);
    cargar();
  }
  const nombre = (id: string) => cat.profesionales.find(p => p.id === id)?.nombre ?? '—';

  return (
    <div className="grid gap-5 md:grid-cols-[1fr_1.2fr]">
      {editable && (
        <form onSubmit={agregar} className="tarjeta space-y-3 p-4">
          <p className="text-[13px] text-grafito-mid">Para especialistas que vienen en fechas puntuales (ej. ecocardiogramas, neumología) o para habilitar un día extra.</p>
          <label className="block"><span className="etiqueta">Profesional</span>
            <select className="campo" value={f.profesional_id} onChange={e => setF({ ...f, profesional_id: e.target.value })}>
              {cat.profesionales.filter(p => p.activo).map(p => <option key={p.id} value={p.id}>{p.nombre}</option>)}
            </select>
          </label>
          <label className="block"><span className="etiqueta">Fecha</span><input type="date" className="campo" value={f.fecha} min={hoy} onChange={e => setF({ ...f, fecha: e.target.value })} /></label>
          <div className="grid grid-cols-2 gap-2">
            <label><span className="etiqueta">Desde</span><input type="time" step={1800} className="campo" value={f.hora_inicio} onChange={e => setF({ ...f, hora_inicio: e.target.value })} /></label>
            <label><span className="etiqueta">Hasta</span><input type="time" step={1800} className="campo" value={f.hora_fin} onChange={e => setF({ ...f, hora_fin: e.target.value })} /></label>
          </div>
          <label className="block"><span className="etiqueta">Nota (opcional)</span><input className="campo" placeholder="Ej. Ecocardiogramas" value={f.nota} onChange={e => setF({ ...f, nota: e.target.value })} /></label>
          {error && <Aviso>{error}</Aviso>}
          <button className="btn-primario w-full">Agregar jornada</button>
        </form>
      )}
      <div>
        <p className="sobretitulo mb-2.5">Próximas jornadas</p>
        {!lista ? <Cargando /> : lista.length === 0 ? (
          <div className="tarjeta px-5 py-8 text-center text-[13px] text-grafito-soft">No hay jornadas especiales cargadas.</div>
        ) : (
          <ul className="tarjeta divide-y divide-linea overflow-hidden">
            {lista.map(j => (
              <li key={j.id} className="flex items-center gap-3 px-4 py-3">
                <span className="min-w-0 flex-1">
                  <span className="block text-[13.5px] text-grafito-deep">{nombre(j.profesional_id)}</span>
                  <span className="block text-[12px] text-grafito-soft">{fechaLarga(j.fecha)} · {j.hora_inicio.slice(0, 5)}–{j.hora_fin.slice(0, 5)}{j.nota ? ` · ${j.nota}` : ''}</span>
                </span>
                {editable && <button onClick={() => quitar(j)} className="text-[12px] text-grafito-soft hover:text-estado-cancelado">Quitar</button>}
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

/* ============================ SERVICIOS ============================ */

interface CambioAuditoria { id: number; registro_id: string; tabla: string; accion: string; cambios: Record<string, { antes?: unknown; despues?: unknown }>; usuario_nombre: string | null; created_at: string }

function TabServicios({ cat, onCambio }: { cat: Catalogo; onCambio: () => void }) {
  const vacio = { nombre: '', profesional_id: '', especialidad: '', precio: '', duracion_min: '30', pct: '70', activo: true };
  const [f, setF] = useState(vacio);
  const [editId, setEditId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [historial, setHistorial] = useState<CambioAuditoria[]>([]);

  async function editar(s: Servicio) {
    setEditId(s.id); setError(null); setOk(null);
    setF({ nombre: s.nombre, profesional_id: s.profesional_id ?? '', especialidad: s.especialidad ?? '', precio: String(s.precio),
      duracion_min: String(s.duracion_min), pct: String(Number(s.porcentaje_profesional)), activo: s.activo });
    window.scrollTo({ top: 0, behavior: 'smooth' });
    const { data } = await db().from('auditoria').select('*').eq('registro_id', s.id).order('created_at', { ascending: false }).limit(20);
    setHistorial((data ?? []) as CambioAuditoria[]);
  }
  function nuevoPara(profId: string) {
    const p = cat.profesionales.find(x => x.id === profId);
    setEditId(null); setHistorial([]); setError(null); setOk(null);
    setF({ ...vacio, profesional_id: profId, especialidad: p?.especialidad && !/por definir/i.test(p.especialidad) ? p.especialidad : '', pct: String(Number(p?.porcentaje_profesional ?? 70)) });
    window.scrollTo({ top: 0, behavior: 'smooth' });
  }
  function cancelar() { setEditId(null); setF(vacio); setError(null); setHistorial([]); }

  const pct = Number(f.pct.replace(',', '.'));
  async function guardar(e: React.FormEvent) {
    e.preventDefault(); setError(null); setOk(null);
    if (!f.nombre.trim()) { setError('Escribí el nombre del servicio.'); return; }
    if (!f.profesional_id) { setError('Elegí el profesional asignado.'); return; }
    if (leerGs(f.precio) <= 0) { setError('Ingresá el precio.'); return; }
    if (!(pct >= 0 && pct <= 100)) { setError('El porcentaje debe estar entre 0 y 100.'); return; }
    const datos = { nombre: f.nombre.trim(), profesional_id: f.profesional_id, especialidad: f.especialidad.trim(), precio: leerGs(f.precio),
      duracion_min: Number(f.duracion_min), porcentaje_profesional: pct, activo: f.activo };
    const { error } = editId
      ? await db().from('servicios').update(datos).eq('id', editId)
      : await db().from('servicios').insert(datos);
    if (error) { setError(mensajeError(error)); return; }
    setOk(editId ? 'Servicio actualizado. El nuevo precio se aplica sólo a los turnos que se agenden desde ahora.' : 'Servicio creado.');
    setEditId(null); setF(vacio); setHistorial([]); onCambio();
  }
  async function alternar(s: Servicio) {
    const { error } = await db().from('servicios').update({ activo: !s.activo }).eq('id', s.id);
    if (error) setError(mensajeError(error)); else onCambio();
  }
  async function borrar(s: Servicio) {
    if (!confirm(`¿Borrar "${s.nombre}"? Sólo se puede si nunca se usó en un turno.`)) return;
    const { error } = await db().from('servicios').delete().eq('id', s.id);
    if (error) setError(mensajeError(error)); else { setOk('Servicio borrado.'); onCambio(); }
  }

  const grupos = cat.profesionales
    .map(p => ({ prof: p, servicios: cat.servicios.filter(s => s.profesional_id === p.id) }));
  const generales = cat.servicios.filter(s => !s.profesional_id);
  const fmtValor = (k: string, v: unknown) => v == null ? '—' : k === 'precio' ? gs(Number(v)) : k === 'porcentaje_profesional' ? `${Number(v)} %` : k === 'activo' ? (v ? 'activo' : 'inactivo') : String(v);
  const ETIQ: Record<string, string> = { precio: 'Precio', porcentaje_profesional: '% profesional', duracion_min: 'Duración', activo: 'Estado', nombre: 'Nombre', especialidad: 'Especialidad', profesional_id: 'Profesional' };

  return (
    <div className="grid gap-5 md:grid-cols-[1fr_1.35fr]">
      <div className="h-fit space-y-3 md:sticky md:top-6">
        <form onSubmit={guardar} className="tarjeta space-y-3 p-4">
          <p className="text-[14px] font-medium text-grafito-deep">{editId ? 'Editar servicio' : 'Nuevo servicio'}</p>
          <label className="block"><span className="etiqueta">Nombre del servicio</span><input className="campo" placeholder="Ej. Ecografía renal" value={f.nombre} onChange={e => setF({ ...f, nombre: e.target.value })} /></label>
          <div className="grid grid-cols-2 gap-2">
            <label><span className="etiqueta">Profesional asignado</span>
              <select className="campo" value={f.profesional_id} onChange={e => setF({ ...f, profesional_id: e.target.value })}>
                <option value="">Elegir…</option>
                {cat.profesionales.map(p => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <label><span className="etiqueta">Especialidad</span><input className="campo" value={f.especialidad} onChange={e => setF({ ...f, especialidad: e.target.value })} /></label>
          </div>
          <div className="grid grid-cols-2 gap-2">
            <label><span className="etiqueta">Precio (Gs.)</span><input className="campo font-medium" inputMode="numeric" value={f.precio ? leerGs(f.precio).toLocaleString('es-PY') : ''} onChange={e => setF({ ...f, precio: e.target.value })} /></label>
            <label><span className="etiqueta">Duración</span>
              <select className="campo" value={f.duracion_min} onChange={e => setF({ ...f, duracion_min: e.target.value })}>
                {[15, 20, 30, 40, 45, 60, 90, 120].map(m => <option key={m} value={m}>{m} minutos</option>)}
              </select>
            </label>
          </div>
          <div className="grid grid-cols-2 gap-2">
            <label><span className="etiqueta">% profesional</span><input className="campo" inputMode="decimal" value={f.pct} onChange={e => setF({ ...f, pct: e.target.value })} /></label>
            <label><span className="etiqueta">% BioHealth</span><input className="campo" inputMode="decimal" value={Number.isFinite(pct) ? String(+(100 - pct).toFixed(2)) : ''} onChange={e => { const b = Number(e.target.value.replace(',', '.')); if (Number.isFinite(b)) setF({ ...f, pct: String(+(100 - b).toFixed(2)) }); }} /></label>
          </div>
          {leerGs(f.precio) > 0 && pct >= 0 && pct <= 100 && (
            <p className="text-[11.5px] text-grafito-soft">Por cada {gs(leerGs(f.precio))}: profesional {gs(repartir(leerGs(f.precio), pct).profesional)} · BioHealth {gs(repartir(leerGs(f.precio), pct).biohealth)}</p>
          )}
          <label className="flex items-center gap-2.5 text-[13.5px]"><input type="checkbox" checked={f.activo} onChange={e => setF({ ...f, activo: e.target.checked })} className="h-4 w-4 accent-[#B08D3F]" /> Activo (se puede elegir al agendar)</label>
          {error && <Aviso>{error}</Aviso>}
          {ok && <Aviso tipo="ok">{ok}</Aviso>}
          <div className="flex gap-2">
            {(editId || f.profesional_id) && <button type="button" onClick={cancelar} className="btn-borde flex-1">Cancelar</button>}
            <button className="btn-primario flex-1">{editId ? 'Guardar cambios' : 'Crear servicio'}</button>
          </div>
          <p className="text-[11px] text-grafito-soft">Los cambios de precio y porcentaje se aplican sólo a turnos nuevos: los turnos ya agendados, cobrados o liquidados conservan su precio histórico.</p>
        </form>
        {editId && historial.length > 0 && (
          <div className="tarjeta p-4">
            <p className="sobretitulo mb-2">Historial de cambios</p>
            <ul className="space-y-2 text-[12px]">
              {historial.map(h => (
                <li key={h.id} className="border-b border-linea pb-2 last:border-none last:pb-0">
                  <p className="text-grafito-soft">{fechaCorta(fechaPY(new Date(h.created_at)))} {horaPY(h.created_at)} · {h.usuario_nombre ?? '—'} · {h.accion}</p>
                  {Object.entries(h.cambios).filter(([k]) => k !== 'profesional_id').map(([k, v]) => (
                    <p key={k} className="text-grafito">{ETIQ[k] ?? k}: {h.accion === 'cambio' ? `${fmtValor(k, v.antes)} → ${fmtValor(k, v.despues)}` : fmtValor(k, v.despues ?? v.antes)}</p>
                  ))}
                </li>
              ))}
            </ul>
          </div>
        )}
      </div>
      <div className="space-y-4">
        {grupos.map(({ prof, servicios: lista }) => (
          <div key={prof.id}>
            <div className="mb-1.5 flex items-center justify-between gap-2">
              <p className="text-[13px] font-medium text-grafito-deep">
                <span className="mr-1.5 inline-block h-2 w-2 rounded-full" style={{ background: prof.color }} />
                {prof.nombre}<span className="font-normal text-grafito-soft"> · {prof.especialidad}</span>
              </p>
              <button onClick={() => nuevoPara(prof.id)} className="text-[12px] font-medium text-oro">+ Servicio</button>
            </div>
            {lista.length === 0 ? (
              <p className="tarjeta px-4 py-3 text-[12.5px] text-grafito-soft">Sin servicios definidos: se agenda como consulta general a {gs(prof.precio_consulta)}.</p>
            ) : (
              <ul className="tarjeta divide-y divide-linea overflow-hidden">
                {lista.map(s => (
                  <li key={s.id} className={`flex flex-wrap items-center gap-x-3 gap-y-1.5 px-4 py-3 ${editId === s.id ? 'bg-oro-wash' : ''}`}>
                    <span className={`min-w-0 flex-1 ${s.activo ? '' : 'opacity-50'}`}>
                      <span className="block text-[13.5px] text-grafito-deep">{s.nombre}{!s.activo && <span className="ml-1.5 rounded-full bg-estado-ausente-bg px-2 py-0.5 text-[10.5px] text-estado-ausente">Inactivo</span>}</span>
                      <span className="block text-[11.5px] text-grafito-soft">{[s.especialidad, `${s.duracion_min} min`, `${Number(s.porcentaje_profesional)} % prof. · ${Number(s.porcentaje_biohealth ?? 100 - Number(s.porcentaje_profesional))} % BioHealth`].filter(Boolean).join(' · ')}</span>
                    </span>
                    <span className={`text-[14px] font-medium text-grafito-deep ${s.activo ? '' : 'opacity-50'}`}>{gs(s.precio)}</span>
                    <span className="flex gap-1.5">
                      <button onClick={() => editar(s)} className="btn-borde px-2.5 py-1.5 text-[12px]">Editar</button>
                      <button onClick={() => alternar(s)} className="btn-borde px-2.5 py-1.5 text-[12px]">{s.activo ? 'Desactivar' : 'Reactivar'}</button>
                      <button onClick={() => borrar(s)} className="rounded-lg px-2 py-1.5 text-[12px] text-grafito-soft hover:text-estado-cancelado" aria-label="Borrar">Borrar</button>
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </div>
        ))}
        {generales.length > 0 && (
          <div>
            <p className="mb-1.5 text-[13px] font-medium text-grafito-deep">Sin profesional asignado</p>
            <ul className="tarjeta divide-y divide-linea overflow-hidden">
              {generales.map(s => (
                <li key={s.id} className="flex items-center gap-3 px-4 py-3">
                  <span className="min-w-0 flex-1 text-[13.5px]">{s.nombre}</span>
                  <span className="text-[14px] font-medium">{gs(s.precio)}</span>
                  <button onClick={() => editar(s)} className="btn-borde px-2.5 py-1.5 text-[12px]">Editar</button>
                </li>
              ))}
            </ul>
          </div>
        )}
      </div>
    </div>
  );
}

/* ============================ AUDITORÍA ============================ */

function TabAuditoria({ cat }: { cat: Catalogo }) {
  const [tabla, setTabla] = useState('');
  const [filas, setFilas] = useState<CambioAuditoria[] | null>(null);
  useEffect(() => {
    let q = db().from('auditoria').select('*').order('created_at', { ascending: false }).limit(200);
    if (tabla) q = q.eq('tabla', tabla);
    q.then(({ data }) => setFilas((data ?? []) as CambioAuditoria[]));
  }, [tabla]);
  const TABLAS: Record<string, string> = { servicios: 'Servicios y precios', profesionales: 'Profesionales', turnos: 'Turnos', pagos: 'Cobros', liquidaciones: 'Liquidaciones', cierres_caja: 'Cierres de caja' };
  const prof = (id: unknown) => cat.profesionales.find(p => p.id === id)?.nombre;
  const valor = (k: string, v: unknown): string => {
    if (v == null) return '—';
    if (['precio', 'precio_lista', 'monto', 'precio_consulta', 'total', 'total_cobrado', 'monto_profesional', 'efectivo_contado', 'efectivo_sistema', 'diferencia'].includes(k)) return gs(Number(v));
    if (k === 'profesional_id') return prof(v) ?? '—';
    if (k === 'inicio') return `${fechaCorta(fechaPY(new Date(String(v))))} ${horaPY(String(v))}`;
    if (typeof v === 'boolean') return v ? 'sí' : 'no';
    if (/_id$/.test(k)) return '…' + String(v).slice(-4);
    return String(v);
  };
  return (
    <div>
      <div className="mb-3 flex flex-wrap items-center gap-2">
        <select className="campo w-auto py-2" value={tabla} onChange={e => setTabla(e.target.value)}>
          <option value="">Todos los cambios</option>
          {Object.entries(TABLAS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
        <p className="text-[12px] text-grafito-soft">Registro automático e inalterable: quién, cuándo, valor anterior y nuevo.</p>
      </div>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta px-5 py-8 text-center text-[13px] text-grafito-soft">Sin cambios registrados.</div> : (
        <ul className="tarjeta divide-y divide-linea overflow-hidden">
          {filas.map(h => (
            <li key={h.id} className="px-4 py-2.5 text-[12.5px]">
              <p className="text-grafito-soft">
                {fechaCorta(fechaPY(new Date(h.created_at)))} {horaPY(h.created_at)} · <b className="font-medium text-grafito">{h.usuario_nombre ?? '—'}</b> · {TABLAS[h.tabla] ?? h.tabla} · {h.accion}
              </p>
              <p className="text-grafito">
                {Object.entries(h.cambios).map(([k, v]) => h.accion === 'cambio' ? `${k}: ${valor(k, v.antes)} → ${valor(k, v.despues)}` : `${k}: ${valor(k, v.despues ?? v.antes)}`).join(' · ')}
              </p>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/* ============================ USUARIOS ============================ */

interface UsuarioFila { id: string; nombre: string; rol: string; activo: boolean; auth_id: string }
const ROLES: { valor: RolAgenda; db: string; label: string }[] = [
  { valor: 'admin', db: 'medico_titular', label: 'Administrador' },
  { valor: 'secretaria', db: 'recepcion', label: 'Secretaría' },
  { valor: 'profesional', db: 'medico_invitado', label: 'Profesional' },
];

function TabUsuarios({ cat, onCambio }: { cat: Catalogo; onCambio: () => void }) {
  const sesion = useSesion();
  const [usuarios, setUsuarios] = useState<UsuarioFila[] | null>(null);
  const [nuevo, setNuevo] = useState({ email: '', nombre: '', rol: 'secretaria' as RolAgenda, password: '', profesional_id: '' });
  const [msg, setMsg] = useState<{ tipo: 'ok' | 'error'; texto: string } | null>(null);
  const [creando, setCreando] = useState(false);

  const cargar = useCallback(async () => {
    const { data } = await db().from('usuarios').select('id, nombre, rol, activo, auth_id').order('nombre');
    setUsuarios((data ?? []) as UsuarioFila[]);
  }, []);
  useEffect(() => { cargar(); }, [cargar]);

  async function actualizar(u: UsuarioFila, cambios: Partial<UsuarioFila>) {
    if (u.id === sesion.usuarioId && (cambios.rol && cambios.rol !== 'medico_titular' || cambios.activo === false)) {
      if (!confirm('Vas a quitarte el rol de administrador. ¿Seguro?')) return;
    }
    const { error } = await db().from('usuarios').update(cambios).eq('id', u.id);
    setMsg(error ? { tipo: 'error', texto: mensajeError(error) } : null);
    cargar();
  }
  async function vincular(usuarioId: string, profesionalId: string) {
    const s = db();
    await s.from('profesionales').update({ usuario_id: null }).eq('usuario_id', usuarioId);
    if (profesionalId) {
      const { error } = await s.from('profesionales').update({ usuario_id: usuarioId }).eq('id', profesionalId);
      if (error) { setMsg({ tipo: 'error', texto: mensajeError(error) }); return; }
    }
    onCambio();
  }
  async function crear(e: React.FormEvent) {
    e.preventDefault(); setMsg(null);
    if (nuevo.password.length < 8) { setMsg({ tipo: 'error', texto: 'La contraseña temporal debe tener al menos 8 caracteres.' }); return; }
    setCreando(true);
    const r = await fetch('/api/agenda/usuarios', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(nuevo) });
    const b = await r.json().catch(() => ({}));
    setCreando(false);
    if (!r.ok) { setMsg({ tipo: 'error', texto: b.error ?? 'No se pudo crear el usuario.' }); return; }
    setMsg({ tipo: 'ok', texto: `Usuario creado. Compartí el email y la contraseña temporal con ${nuevo.nombre} por un medio privado.` });
    setNuevo({ email: '', nombre: '', rol: 'secretaria', password: '', profesional_id: '' });
    cargar(); onCambio();
  }
  const profDe = (uid: string) => cat.profesionales.find(p => p.usuario_id === uid)?.id ?? '';

  return (
    <div className="grid gap-5 md:grid-cols-[1.3fr_1fr]">
      <div>
        {msg && <div className="mb-3"><Aviso tipo={msg.tipo}>{msg.texto}</Aviso></div>}
        {!usuarios ? <Cargando /> : (
          <ul className="tarjeta divide-y divide-linea overflow-hidden">
            {usuarios.map(u => (
              <li key={u.id} className={`space-y-2 px-4 py-3 ${u.activo ? '' : 'opacity-55'}`}>
                <div className="flex items-center justify-between gap-2">
                  <span className="text-[14px] font-medium text-grafito-deep">{u.nombre}{u.id === sesion.usuarioId ? ' (vos)' : ''}</span>
                  <label className="flex items-center gap-1.5 text-[12px] text-grafito-soft">
                    <input type="checkbox" checked={u.activo} onChange={e => actualizar(u, { activo: e.target.checked })} className="accent-[#B08D3F]" /> Activo
                  </label>
                </div>
                <div className="grid grid-cols-2 gap-2">
                  <select className="campo py-2" value={u.rol} onChange={e => actualizar(u, { rol: e.target.value })}>
                    {ROLES.map(r => <option key={r.db} value={r.db}>{r.label}</option>)}
                  </select>
                  <select className="campo py-2" value={profDe(u.id)} onChange={e => vincular(u.id, e.target.value)} disabled={u.rol !== 'medico_invitado' && u.rol !== 'medico_titular'}>
                    <option value="">Sin profesional vinculado</option>
                    {cat.profesionales.map(p => <option key={p.id} value={p.id} disabled={!!p.usuario_id && p.usuario_id !== u.id}>{p.nombre}</option>)}
                  </select>
                </div>
              </li>
            ))}
          </ul>
        )}
        <p className="mt-2.5 text-[11.5px] text-grafito-soft">
          Administrador: todo. Secretaría: agenda, pacientes, cobros y WhatsApp (sin módulo clínico ni liquidación). Profesional: sólo su agenda, sus turnos y su liquidación.
        </p>
      </div>
      <form onSubmit={crear} className="tarjeta h-fit space-y-3 p-4">
        <p className="text-[14px] font-medium text-grafito-deep">Nuevo usuario</p>
        <input className="campo" placeholder="Nombre" required value={nuevo.nombre} onChange={e => setNuevo({ ...nuevo, nombre: e.target.value })} />
        <input className="campo" type="email" placeholder="Email" required value={nuevo.email} onChange={e => setNuevo({ ...nuevo, email: e.target.value })} />
        <input className="campo" type="text" placeholder="Contraseña temporal (mín. 8)" required autoComplete="new-password" value={nuevo.password} onChange={e => setNuevo({ ...nuevo, password: e.target.value })} />
        <select className="campo" value={nuevo.rol} onChange={e => setNuevo({ ...nuevo, rol: e.target.value as RolAgenda })}>
          {ROLES.map(r => <option key={r.valor} value={r.valor}>{r.label}</option>)}
        </select>
        {nuevo.rol !== 'secretaria' && (
          <select className="campo" value={nuevo.profesional_id} onChange={e => setNuevo({ ...nuevo, profesional_id: e.target.value })}>
            <option value="">Vincular a profesional…</option>
            {cat.profesionales.filter(p => !p.usuario_id).map(p => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </select>
        )}
        <button disabled={creando} className="btn-primario w-full">{creando ? 'Creando…' : 'Crear usuario'}</button>
      </form>
    </div>
  );
}

/* ============================ CLÍNICA Y WHATSAPP ============================ */

function TabClinica({ config, onCambio }: { config: ConfigAgenda; onCambio: () => void }) {
  const [f, setF] = useState(config);
  const [msg, setMsg] = useState<{ tipo: 'ok' | 'error'; texto: string } | null>(null);

  async function guardar(e: React.FormEvent) {
    e.preventDefault();
    const { tenant_id, ...datos } = f;
    const { error } = await db().from('config_agenda').update({ ...datos, updated_at: new Date().toISOString() }).eq('tenant_id', tenant_id);
    setMsg(error ? { tipo: 'error', texto: mensajeError(error) } : { tipo: 'ok', texto: 'Configuración guardada.' });
    if (!error) onCambio();
  }
  const ejemplo = `Variables: {paciente} {profesional} {fecha} {hora} {clinica} {direccion}`;

  return (
    <form onSubmit={guardar} className="grid gap-5 md:grid-cols-2">
      <div className="tarjeta space-y-3 p-4">
        <p className="sobretitulo">Clínica</p>
        <label className="block"><span className="etiqueta">Nombre</span><input className="campo" value={f.nombre_clinica} onChange={e => setF({ ...f, nombre_clinica: e.target.value })} /></label>
        <label className="block"><span className="etiqueta">Dirección</span><input className="campo" value={f.direccion} onChange={e => setF({ ...f, direccion: e.target.value })} /></label>
        <label className="block"><span className="etiqueta">WhatsApp de la clínica</span><input className="campo" value={f.telefono_whatsapp} onChange={e => setF({ ...f, telefono_whatsapp: e.target.value })} /></label>
        <label className="block"><span className="etiqueta">Intervalo de la agenda</span>
          <select className="campo" value={f.intervalo_min} onChange={e => setF({ ...f, intervalo_min: Number(e.target.value) })}>
            {[15, 20, 30, 60].map(m => <option key={m} value={m}>Turnos cada {m} minutos</option>)}
          </select>
        </label>
      </div>

      <div className="tarjeta space-y-3 p-4">
        <p className="sobretitulo">Recordatorio automático</p>
        <label className="flex items-center gap-2.5 text-[14px]">
          <input type="checkbox" checked={f.recordatorio_auto} onChange={e => setF({ ...f, recordatorio_auto: e.target.checked })} className="h-4 w-4 accent-[#B08D3F]" />
          Enviar recordatorio automático
        </label>
        <label className="block"><span className="etiqueta">Horas antes del turno</span>
          <input type="number" min={1} max={72} className="campo" value={f.recordatorio_horas} onChange={e => setF({ ...f, recordatorio_horas: Number(e.target.value) || 24 })} />
        </label>
        <p className="text-[12px] text-grafito-soft">
          El envío automático usa la API oficial de WhatsApp Business (Meta), que exige una plantilla aprobada. Sin esos datos, los recordatorios quedan listos en la sección WhatsApp para enviarlos con un toque.
        </p>
        <label className="block"><span className="etiqueta">Phone number ID (WhatsApp Business)</span><input className="campo" value={f.whatsapp_phone_number_id ?? ''} onChange={e => setF({ ...f, whatsapp_phone_number_id: e.target.value || null })} /></label>
        <div className="grid grid-cols-[2fr_1fr] gap-2">
          <label><span className="etiqueta">Nombre de la plantilla aprobada</span><input className="campo" placeholder="recordatorio_turno" value={f.whatsapp_template_recordatorio ?? ''} onChange={e => setF({ ...f, whatsapp_template_recordatorio: e.target.value || null })} /></label>
          <label><span className="etiqueta">Idioma</span><input className="campo" value={f.whatsapp_template_idioma} onChange={e => setF({ ...f, whatsapp_template_idioma: e.target.value })} /></label>
        </div>
        <p className="text-[11.5px] text-grafito-soft">La plantilla debe tener 4 variables en este orden: paciente, profesional, fecha, hora.</p>
      </div>

      <div className="tarjeta space-y-3 p-4 md:col-span-2">
        <p className="sobretitulo">Mensajes manuales</p>
        <label className="block"><span className="etiqueta">Confirmación de turno</span><textarea rows={3} className="campo" value={f.plantilla_confirmacion} onChange={e => setF({ ...f, plantilla_confirmacion: e.target.value })} /></label>
        <label className="block"><span className="etiqueta">Recordatorio</span><textarea rows={3} className="campo" value={f.plantilla_recordatorio} onChange={e => setF({ ...f, plantilla_recordatorio: e.target.value })} /></label>
        <p className="text-[11.5px] text-grafito-soft">{ejemplo}</p>
      </div>

      <div className="md:col-span-2">
        {msg && <div className="mb-3"><Aviso tipo={msg.tipo}>{msg.texto}</Aviso></div>}
        <button className="btn-primario w-full md:w-auto md:px-8">Guardar configuración</button>
      </div>
    </form>
  );
}

