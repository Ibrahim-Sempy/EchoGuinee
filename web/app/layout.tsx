import type { Metadata, Viewport } from "next";
import "./globals.css";
import { SyncBoot } from "@/components/ui";

export const metadata: Metadata = {
  title: "EchoGuinée — Nos langues. Nos voix. Notre avenir.",
  description: "Plateforme de collecte, d'annotation et de validation de données vocales en langues guinéennes.",
  icons: { icon: "/icon-192.png", apple: "/apple-touch-icon.png" },
  appleWebApp: { capable: true, title: "EchoGuinée", statusBarStyle: "default" },
};

export const viewport: Viewport = { width: "device-width", initialScale: 1, themeColor: "#0B1F3B" };

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="fr">
      <body>
        <SyncBoot />
        {children}
      </body>
    </html>
  );
}
