import { fechaLarga, fechaPY, horaPY } from './tiempo';

/**
 * Normaliza un celular paraguayo a formato internacional sin '+':
 *  '0973 913 205' → '595973913205'; '+595 981 111 222' → '595981111222'.
 * Devuelve null si no parece un número válido.
 */
export function telefonoInternacional(tel: string | null | undefined): string | null {
  let d = String(tel ?? '').replace(/\D/g, '');
  if (!d) return null;
  if (d.startsWith('00')) d = d.slice(2);
  if (d.startsWith('595')) return d.length >= 11 ? d : null;
  if (d.startsWith('0')) d = d.slice(1);
  if (d.length === 9) return '595' + d;
  return d.length >= 10 ? d : null;
}

export function linkWhatsApp(tel: string | null | undefined, texto: string): string | null {
  const n = telefonoInternacional(tel);
  if (!n) return null;
  return `https://wa.me/${n}?text=${encodeURIComponent(texto)}`;
}

export interface DatosMensaje {
  paciente: string;
  profesional: string;
  inicio: string;
  clinica: string;
  direccion: string;
}

/** Reemplaza {paciente}, {profesional}, {fecha}, {hora}, {clinica}, {direccion} */
export function renderPlantilla(plantilla: string, d: DatosMensaje): string {
  const valores: Record<string, string> = {
    paciente: d.paciente.split(' ')[0] || d.paciente,
    paciente_completo: d.paciente,
    profesional: d.profesional,
    fecha: fechaLarga(fechaPY(new Date(d.inicio))),
    hora: horaPY(d.inicio),
    clinica: d.clinica,
    direccion: d.direccion,
  };
  return plantilla.replace(/\{(\w+)\}/g, (m, k) => (k in valores ? valores[k] : m));
}
