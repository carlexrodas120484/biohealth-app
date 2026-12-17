import type { Metadata, Viewport } from 'next';
import './globals.css';

export const metadata: Metadata = {
  title: 'BioHealth – Medicina Avanzada',
  description: 'Agenda médica y sistema clínico de BioHealth Medicina Avanzada, Ayolas.',
  applicationName: 'BioHealth',
  manifest: '/manifest.webmanifest',
  appleWebApp: { capable: true, title: 'BioHealth', statusBarStyle: 'default' },
  icons: {
    icon: [{ url: '/icons/icon-192.png', sizes: '192x192', type: 'image/png' }],
    apple: [{ url: '/icons/apple-touch-icon.png', sizes: '180x180' }],
  },
  formatDetection: { telephone: false },
};

export const viewport: Viewport = {
  width: 'device-width',
  initialScale: 1,
  viewportFit: 'cover',
  themeColor: '#FFFFFF',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="es">
      <body className="bg-crema font-sans text-choco antialiased">{children}</body>
    </html>
  );
}
