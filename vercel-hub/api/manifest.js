const REPO_OWNER = "Bvesroy";
const REPO_NAME = "TailDroid";
const RELEASE_TAG = "companion-latest";
const REPO_URL = `https://github.com/${REPO_OWNER}/${REPO_NAME}`;
const DEFAULT_APK_URL = `${REPO_URL}/releases/download/${RELEASE_TAG}/taildroid-companion.apk`;

const DEFAULT_MANIFEST = {
  companionVersionCode: 2,
  companionVersionName: "1.2.0",
  apkUrl: DEFAULT_APK_URL,
  repoUrl: REPO_URL,
  stunServers: ["stun:stun.l.google.com:19302"],
  updatedAt: "2026-01-01T00:00:00.000Z"
};

async function fetchLatestGitHubRelease() {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), 2500);

  try {
    const response = await fetch(
      `https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/releases/tags/${RELEASE_TAG}`,
      {
        headers: {
          Accept: "application/vnd.github+json",
          "User-Agent": "taildroid-hub"
        },
        signal: controller.signal
      }
    );

    if (!response.ok) {
      return null;
    }

    const release = await response.json();
    const assets = Array.isArray(release.assets) ? release.assets : [];
    const apkAsset =
      assets.find((asset) => asset.name === "taildroid-companion.apk") ||
      assets.find((asset) => typeof asset.name === "string" && asset.name.endsWith(".apk"));

    const apkUrl = apkAsset?.browser_download_url || DEFAULT_APK_URL;
    const updatedAt = apkAsset?.updated_at || release.published_at || release.created_at || new Date().toISOString();

    let companionVersionName = DEFAULT_MANIFEST.companionVersionName;
    if (typeof release.name === "string") {
      const versionMatch = release.name.match(/v?(\d+\.\d+\.\d+)/);
      if (versionMatch) {
        companionVersionName = versionMatch[1];
      }
    }

    return {
      ...DEFAULT_MANIFEST,
      companionVersionName,
      apkUrl,
      updatedAt
    };
  } catch {
    return null;
  } finally {
    clearTimeout(timeoutId);
  }
}

module.exports = async function handler(req, res) {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, HEAD, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type");

  if (req.method === "OPTIONS") {
    return res.status(204).end();
  }

  if (req.method !== "GET" && req.method !== "HEAD") {
    return res.status(405).json({ error: "Method not allowed" });
  }

  const dynamicManifest = await fetchLatestGitHubRelease();
  const manifest = dynamicManifest || {
    ...DEFAULT_MANIFEST,
    updatedAt: new Date().toISOString()
  };

  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "s-maxage=300, stale-while-revalidate=600");

  return res.status(200).json(manifest);
};
