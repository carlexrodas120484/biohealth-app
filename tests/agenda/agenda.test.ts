import { describe, expect, it } from 'vitest';
import { diaSemanaISO, fechaLarga, fechaPY, horaPY, instantePY, lunesDe, rangoDia, sumarDias } from '@/lib/agenda/tiempo';
import { gs, leerGs, mensajeError } from '@/lib/agenda/formato';
import { linkWhatsApp, renderPlantilla, telefonoInternacional } from '@/lib/agenda/whatsapp';
import { bloquesDelDia, generarSlots, profesionalesDelDia, textoHorario } from '@/lib/agenda/slots';
import { repartir, saldoTurno, type Horario, type Jornada, type Profesional, type Turno } from '@/lib/agenda/tipos';

describe('zona horaria America/Asuncion', () => {
  it('convierte hora de pared de Asunción a UTC (UTC-3)', () => {
    expect(instantePY('2026-12-21', '08:00').toISOString()).toBe('2026-12-21T11:00:00.000Z');
    expect(instantePY('2026-07-01', '14:30').toISOString()).toBe('2026-07-01T17:30:00.000Z');
  });
  it('lee fecha y hora en Asunción aunque el instante sea de otro día en UTC', () => {
    const d = new Date('2026-12-22T01:30:00Z'); // 21/12 22:30 en Asunción
    expect(fechaPY(d)).toBe('2026-12-21');
    expect(horaPY(d)).toBe('22:30');
  });
  it('rango del día y utilidades de calendario', () => {
    expect(rangoDia('2026-12-21')).toEqual({ desde: '2026-12-21T03:00:00.000Z', hasta: '2026-12-22T03:00:00.000Z' });
    expect(diaSemanaISO('2026-12-21')).toBe(1); // lunes
    expect(diaSemanaISO('2026-12-27')).toBe(7); // domingo
    expect(lunesDe('2026-12-24')).toBe('2026-12-21');
    expect(sumarDias('2026-12-31', 1)).toBe('2027-01-01');
    expect(fechaLarga('2026-12-23')).toBe('Miércoles 23 de diciembre');
  });
});

describe('guaraníes', () => {
  it('formatea y lee montos', () => {
    expect(gs(150000)).toBe('Gs. 150.000');
    expect(gs(1400000)).toBe('Gs. 1.400.000');
    expect(gs(0)).toBe('Gs. 0');
    expect(leerGs('Gs. 150.000')).toBe(150000);
    expect(leerGs('')).toBe(0);
  });
  it('traduce errores de superposición', () => {
    expect(mensajeError({ code: '23P01', message: 'violates exclusion constraint "turnos_sin_superposicion_profesional"' }))
      .toMatch(/ocupado/);
    expect(mensajeError({ code: '23P01', message: '"turnos_sin_superposicion_paciente"' })).toMatch(/paciente/);
  });
});

describe('WhatsApp', () => {
  it('normaliza celulares paraguayos', () => {
    expect(telefonoInternacional('0973 913 205')).toBe('595973913205');
    expect(telefonoInternacional('+595 981 111-222')).toBe('595981111222');
    expect(telefonoInternacional('981111222')).toBe('595981111222');
    expect(telefonoInternacional('123')).toBeNull();
    expect(telefonoInternacional(null)).toBeNull();
  });
  it('arma el link y la plantilla', () => {
    const txt = renderPlantilla('Hola {paciente}, turno con {profesional} el {fecha} a las {hora} en {clinica}.', {
      paciente: 'Ana Benítez', profesional: 'Dr. Carlos Rodas', inicio: '2026-12-21T11:00:00Z',
      clinica: 'BioHealth', direccion: 'Ayolas',
    });
    expect(txt).toBe('Hola Ana, turno con Dr. Carlos Rodas el Lunes 21 de diciembre a las 08:00 en BioHealth.');
    expect(linkWhatsApp('0981111222', 'Hola')).toBe('https://wa.me/595981111222?text=Hola');
  });
});

const prof = (id: string): Profesional => ({
  id, nombre: id, especialidad: '', telefono: null, color: '#000', precio_consulta: 150000,
  duracion_min: 30, porcentaje_profesional: 70, orden: 0, activo: true, usuario_id: null,
});
const horarios: Horario[] = [
  { id: 'h1', profesional_id: 'carlos', dia_semana: 1, hora_inicio: '08:00:00', hora_fin: '10:00:00', activo: true },
  { id: 'h2', profesional_id: 'carlos', dia_semana: 1, hora_inicio: '15:00:00', hora_fin: '16:00:00', activo: true },
];
const jornadas: Jornada[] = [
  { id: 'j1', profesional_id: 'alesia', fecha: '2026-12-21', hora_inicio: '09:00:00', hora_fin: '10:00:00', nota: 'Ecocardiogramas' },
];
const turno = (id: string, ini: string, fin: string, estado: Turno['estado'] = 'confirmado'): Turno => ({
  id, profesional_id: 'carlos', paciente_id: 'p', servicio_id: null, inicio: ini, fin, estado, motivo: null,
  notas: null, precio: 150000, precio_lista: 150000, porcentaje_profesional: 70, confirmacion_enviada_at: null, recordatorio_enviado_at: null,
});

describe('grilla de turnos de 30 minutos', () => {
  it('genera slots del horario semanal', () => {
    const b = bloquesDelDia('carlos', '2026-12-21', horarios, jornadas);
    expect(textoHorario(b)).toBe('08:00–10:00 · 15:00–16:00');
    const s = generarSlots('2026-12-21', b, []);
    expect(s.map(x => x.hora)).toEqual(['08:00', '08:30', '09:00', '09:30', '15:00', '15:30']);
    expect(s.every(x => x.estado === 'libre')).toBe(true);
  });
  it('marca estados, ocupa slots de turnos largos y libera cancelados', () => {
    const b = bloquesDelDia('carlos', '2026-12-21', horarios, jornadas);
    const s = generarSlots('2026-12-21', b, [
      turno('a', '2026-12-21T11:00:00Z', '2026-12-21T12:00:00Z', 'confirmado'), // 08:00–09:00
      turno('b', '2026-12-21T12:00:00Z', '2026-12-21T12:30:00Z', 'cancelado'),  // 09:00 cancelado
      turno('c', '2026-12-21T12:30:00Z', '2026-12-21T13:00:00Z', 'por_confirmar'),
    ]);
    expect(s.find(x => x.hora === '08:00')).toMatchObject({ estado: 'confirmado', continuacion: false });
    expect(s.find(x => x.hora === '08:30')).toMatchObject({ estado: 'confirmado', continuacion: true });
    expect(s.find(x => x.hora === '09:00')?.estado).toBe('libre');
    expect(s.find(x => x.hora === '09:30')?.estado).toBe('por_confirmar');
  });
  it('muestra sobreturnos fuera de horario', () => {
    const b = bloquesDelDia('carlos', '2026-12-21', horarios, jornadas);
    const s = generarSlots('2026-12-21', b, [turno('x', '2026-12-21T20:00:00Z', '2026-12-21T20:30:00Z')]);
    expect(s.find(x => x.extra)).toMatchObject({ hora: '17:00', estado: 'confirmado' });
  });
  it('incluye jornadas puntuales y lista quién atiende ese día', () => {
    const ps = profesionalesDelDia('2026-12-21', [prof('carlos'), prof('alesia'), prof('charly')], horarios, jornadas, []);
    expect(ps.map(p => p.id)).toEqual(['carlos', 'alesia']);
    const martes = profesionalesDelDia('2026-12-22', [prof('carlos'), prof('alesia')], horarios, jornadas, []);
    expect(martes).toEqual([]);
  });
});

describe('saldo del turno', () => {
  it('descuenta seña y pagos una sola vez, ignora anulados', () => {
    expect(saldoTurno({
      precio: 150000,
      pagos: [
        { id: '1', monto: 50000, tipo: 'sena', anulado: false, metodo: 'transferencia', liquidacion_id: null },
        { id: '2', monto: 100000, tipo: 'pago', anulado: true, metodo: 'efectivo', liquidacion_id: null },
        { id: '3', monto: 30000, tipo: 'pago', anulado: false, metodo: 'qr', liquidacion_id: null },
      ],
    })).toEqual({ pagado: 80000, senas: 50000, saldo: 70000 });
  });
  it('reparte entre profesional y BioHealth', () => {
    expect(repartir(200000, 70)).toEqual({ profesional: 140000, biohealth: 60000 });
    expect(repartir(250000, 62.5)).toEqual({ profesional: 156250, biohealth: 93750 });
  });
});
