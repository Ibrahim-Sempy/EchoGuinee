// Démonstration sur téléphone, sur le même Wi-Fi, SANS mise en ligne publique.
// Le micro des navigateurs exige HTTPS : ce relais HTTPS (certificat auto-signé) renvoie vers le site local.
//
//   1. npm run start            (site sur http://127.0.0.1:3000)
//   2. npm run https-lan        (relais sur https://<IP-du-PC>:3443)
//   3. Sur le téléphone (même Wi-Fi) : ouvrir l'adresse affichée, accepter l'avertissement de certificat une fois.
//
// Le certificat est créé dans web/certs/ (ignoré par git). Windows peut demander d'autoriser Node.js
// sur le réseau privé : accepter uniquement « Réseaux privés ».
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import https from "node:https";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const TARGET_PORT = Number(process.env.TARGET_PORT || 3000);
const PORT = Number(process.env.HTTPS_PORT || 3443);

const ips = Object.values(os.networkInterfaces()).flat()
  .filter((i) => i && i.family === "IPv4" && !i.internal).map((i) => i.address);
if (!ips.length) {
  console.error("Aucune adresse réseau locale trouvée : le PC est-il connecté au Wi-Fi ?");
  process.exit(1);
}

const dir = path.join(root, "certs");
const key = path.join(dir, "lan-key.pem");
const cert = path.join(dir, "lan-cert.pem");
const stamp = path.join(dir, "lan-ips.txt");
const wanted = ips.sort().join(",");
if (!fs.existsSync(cert) || !fs.existsSync(stamp) || fs.readFileSync(stamp, "utf8") !== wanted) {
  fs.mkdirSync(dir, { recursive: true });
  const san = ["DNS:localhost", "IP:127.0.0.1", ...ips.map((ip) => `IP:${ip}`)].join(",");
  execFileSync("openssl", [
    "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30",
    "-keyout", key, "-out", cert, "-subj", "/CN=EchoGuinee demo locale", "-addext", `subjectAltName=${san}`,
  ], { stdio: "ignore" });
  fs.writeFileSync(stamp, wanted);
}

const server = https.createServer({ key: fs.readFileSync(key), cert: fs.readFileSync(cert) }, (req, res) => {
  const upstream = http.request(
    { host: "127.0.0.1", port: TARGET_PORT, method: req.method, path: req.url,
      headers: { ...req.headers, "x-forwarded-proto": "https", "x-forwarded-for": req.socket.remoteAddress } },
    (up) => {
      res.writeHead(up.statusCode || 502, up.headers);
      up.pipe(res);
    },
  );
  upstream.on("error", () => {
    res.writeHead(502, { "Content-Type": "text/plain; charset=utf-8" });
    res.end(`Le site EchoGuinée ne répond pas sur le port ${TARGET_PORT}. Lance d'abord « npm run start ».`);
  });
  req.pipe(upstream);
});

server.listen(PORT, process.env.LISTEN_HOST || "0.0.0.0", () => {
  console.log("Relais HTTPS EchoGuinée prêt. Sur le téléphone (même Wi-Fi), ouvre :");
  for (const ip of ips) console.log(`   https://${ip}:${PORT}`);
  console.log("Accepte l'avertissement de certificat (auto-signé, réseau local uniquement). Ctrl+C pour arrêter.");
});
