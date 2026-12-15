import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.dirname(fileURLToPath(import.meta.url));

/** @type {import('next').NextConfig} */
const api = process.env.ECHO_API_URL || "http://127.0.0.1:8010";

const nextConfig = {
  reactStrictMode: true,
  // Dossier de build séparable (tests isolés sans écraser le build principal).
  distDir: process.env.NEXT_DIST_DIR || ".next",
  webpack(config) {
    config.resolve.alias["@"] = root;
    return config;
  },
  // Le navigateur appelle /api/v1/* sur le même domaine : pas de CORS, cookies et micro en contexte sûr.
  async rewrites() {
    return [{ source: "/api/v1/:path*", destination: `${api}/api/v1/:path*` }];
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "Referrer-Policy", value: "same-origin" },
          { key: "Permissions-Policy", value: "microphone=(self), camera=(), geolocation=()" },
          { key: "X-Frame-Options", value: "DENY" },
        ],
      },
    ];
  },
};

export default nextConfig;
