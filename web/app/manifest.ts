import type { MetadataRoute } from "next";

// Rend EchoGuinée installable sur téléphone (« Ajouter à l'écran d'accueil »).
export default function manifest(): MetadataRoute.Manifest {
  return {
    name: "EchoGuinée — Nos langues. Nos voix. Notre avenir.",
    short_name: "EchoGuinée",
    description: "Contribue avec ta voix à la constitution d'un patrimoine de données en langues guinéennes.",
    lang: "fr",
    start_url: "/accueil",
    scope: "/",
    display: "standalone",
    orientation: "portrait",
    background_color: "#FFFFFF",
    theme_color: "#0B1F3B",
    categories: ["education", "social"],
    icons: [
      { src: "/icon-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
      { src: "/icon-512.png", sizes: "512x512", type: "image/png", purpose: "any" },
      { src: "/icon-maskable-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
  };
}
