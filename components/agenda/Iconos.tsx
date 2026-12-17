type P = { className?: string };
const base = (d: React.ReactNode, className = 'h-5 w-5') => (
  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.7} strokeLinecap="round" strokeLinejoin="round" className={className} aria-hidden>
    {d}
  </svg>
);

export const IconoInicio = ({ className }: P) => base(<><path d="M3 10.5 12 3l9 7.5" /><path d="M5 9.5V21h14V9.5" /><path d="M10 21v-6h4v6" /></>, className);
export const IconoAgenda = ({ className }: P) => base(<><rect x="3" y="4.5" width="18" height="16.5" rx="2.5" /><path d="M3 9.5h18M8 2.5v4M16 2.5v4" /><path d="M7.5 13.5h3M13.5 13.5h3M7.5 17h3" /></>, className);
export const IconoPacientes = ({ className }: P) => base(<><circle cx="9" cy="8" r="3.5" /><path d="M2.5 20c.8-3.6 3.4-5.5 6.5-5.5s5.7 1.9 6.5 5.5" /><path d="M16 4.8a3.3 3.3 0 0 1 0 6.4M18.5 14.8c1.6.7 2.6 2.4 3 5.2" /></>, className);
export const IconoCobros = ({ className }: P) => base(<><rect x="2.5" y="5.5" width="19" height="13" rx="2.5" /><circle cx="12" cy="12" r="2.6" /><path d="M6 9v.01M18 15v.01" /></>, className);
export const IconoWhatsApp = ({ className }: P) => base(<><path d="M20.5 11.6a8.5 8.5 0 0 1-12.6 7.4L3.5 20.5l1.6-4.2A8.5 8.5 0 1 1 20.5 11.6Z" /><path d="M9 8.6c.3 2.7 2.7 5.3 5.6 6 .6-.1 1.1-.7 1.3-1.3l-1.6-.9-.9.8c-1-.5-1.9-1.4-2.4-2.4l.8-.9-.9-1.6c-.6.2-1.2.7-1.3 1.3Z" /></>, className);
export const IconoLiquidacion = ({ className }: P) => base(<><path d="M4 20V10M10 20V4M16 20v-7M22 20H2" /></>, className);
export const IconoConfig = ({ className }: P) => base(<><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1A2 2 0 1 1 4.3 17l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1A2 2 0 1 1 7 4.3l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1A2 2 0 1 1 19.7 7l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z" /></>, className);
export const IconoClinica = ({ className }: P) => base(<><path d="M9 3h6v6h6v6h-6v6H9v-6H3V9h6Z" /></>, className);
export const IconoMas = ({ className }: P) => base(<><circle cx="5" cy="12" r="1.3" /><circle cx="12" cy="12" r="1.3" /><circle cx="19" cy="12" r="1.3" /></>, className);
export const IconoSalir = ({ className }: P) => base(<><path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3" /><path d="M10 17l-5-5 5-5M5 12h11" /></>, className);
export const IconoX = ({ className }: P) => base(<path d="M6 6l12 12M18 6 6 18" />, className);
export const IconoBuscar = ({ className }: P) => base(<><circle cx="11" cy="11" r="6.5" /><path d="m20 20-4-4" /></>, className);
export const IconoIzq = ({ className }: P) => base(<path d="m15 18-6-6 6-6" />, className);
export const IconoDer = ({ className }: P) => base(<path d="m9 18 6-6-6-6" />, className);
export const IconoMasCirculo = ({ className }: P) => base(<><circle cx="12" cy="12" r="9" /><path d="M12 8v8M8 12h8" /></>, className);

/** Átomo de la marca BioHealth */
export function LogoAtomo({ className = 'h-8 w-8' }: P) {
  return (
    <svg viewBox="0 0 48 48" className={className} aria-hidden>
      <g fill="none" stroke="#B08D3F" strokeWidth="2">
        <ellipse cx="24" cy="24" rx="20" ry="7.5" />
        <ellipse cx="24" cy="24" rx="20" ry="7.5" transform="rotate(60 24 24)" />
        <ellipse cx="24" cy="24" rx="20" ry="7.5" transform="rotate(120 24 24)" />
      </g>
      <circle cx="24" cy="24" r="3.6" fill="#B08D3F" />
    </svg>
  );
}
