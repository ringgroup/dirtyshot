import { createHash } from "node:crypto";

const repo = "ringgroup/dirtyshot";
const filename = "DirtyShot-arm64.dmg";
const userAgent = "DirtyShot-Downloads";
// Keep installs working if GitHub rate-limits anonymous release lookups.
let lastKnown = {
  tag: "v0.1.1-alpha.1",
  size: 575663,
  digest: "sha256:4dde6f45738611650af395884790add12255698fcc157633cc45bf6caad9f7b5",
};

async function findInstaller() {
  // GitHub's /releases/latest excludes public preview releases.
  try {
    const response = await fetch(`https://api.github.com/repos/${repo}/releases?per_page=30`, {
      headers: { Accept: "application/vnd.github+json", "User-Agent": userAgent },
      signal: AbortSignal.timeout(4000),
    });
    if (!response.ok) throw new Error(`GitHub returned ${response.status}`);
    const releases = await response.json();
    releases.sort((a, b) => Date.parse(b.published_at) - Date.parse(a.published_at));
    for (const { tag_name: tag, draft, published_at, assets } of releases) {
      if (draft || !published_at || !/^v[0-9][\w.-]*$/.test(tag)) continue;
      const asset = assets.find(a => a.name === filename && a.state === "uploaded" && a.size > 0);
      if (asset) return { tag, size: asset.size, digest: asset.digest };
    }
    return null;
  } catch (error) {
    console.warn("Using last known DirtyShot installer", error.message);
    return lastKnown;
  }
}

function unavailable() {
  return new Response("The DirtyShot installer is temporarily unavailable. Please try again shortly.", {
    status: 503, headers: { "Cache-Control": "no-store", "Retry-After": "60" },
  });
}

export default {
  async fetch(request) {
    if (!["GET", "HEAD"].includes(request.method)) {
      return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
    }
    const installer = await findInstaller();
    if (!installer) return unavailable();
    const { tag, size, digest } = installer;
    const url = `https://github.com/${repo}/releases/download/${tag}/${filename}`;
    // Larger future builds go straight to the attachment, outside the function payload limit.
    if (size > 4_000_000) return Response.redirect(url, 302);
    try {
      const asset = await fetch(url, {
        headers: { "User-Agent": userAgent },
        signal: AbortSignal.timeout(12000),
      });
      if (!asset.ok) return unavailable();
      const bytes = await asset.arrayBuffer();
      if (bytes.byteLength !== size || (digest && digest !== "sha256:" + createHash("sha256").update(new Uint8Array(bytes)).digest("hex"))) {
        console.error("Invalid release asset", tag);
        return unavailable();
      }
      lastKnown = installer;
      return new Response(request.method === "HEAD" ? null : bytes, {
        headers: {
          "Content-Disposition": `attachment; filename="${filename}"`,
          "Content-Type": "application/x-apple-diskimage",
          "Content-Length": String(size),
          "X-Content-Type-Options": "nosniff",
          "X-DirtyShot-Version": tag,
          "Cache-Control": "public, max-age=0, must-revalidate",
          "Vercel-CDN-Cache-Control": "public, s-maxage=120",
        },
      });
    } catch (error) {
      console.error("Installer fetch failed", error.message);
      return unavailable();
    }
  },
};
