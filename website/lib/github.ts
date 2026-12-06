const API = "https://api.github.com/repos/Onmaynec/NexRoute";
const repositoryUrl = "https://github.com/Onmaynec/NexRoute";

export type ReleaseAsset = {
  name: string;
  browser_download_url: string;
  size: number;
};

export type StableRelease = {
  tagName: string;
  version: string;
  name: string;
  publishedAt: string | null;
  htmlUrl: string;
  body: string;
  archive: ReleaseAsset | null;
  checksum: ReleaseAsset | null;
};

export type RepositoryStats = {
  stars: number | null;
  forks: number | null;
  htmlUrl: string;
};

type GitHubRelease = {
  tag_name: string;
  name: string | null;
  published_at: string | null;
  html_url: string;
  body: string | null;
  draft: boolean;
  prerelease: boolean;
  assets: ReleaseAsset[];
};

function headers(): HeadersInit {
  const value: Record<string, string> = {
    Accept: "application/vnd.github+json",
    "User-Agent": "NexRoute-Website",
    "X-GitHub-Api-Version": "2022-11-28",
  };
  if (process.env.GITHUB_TOKEN) {
    value.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  }
  return value;
}

function requestOptions(revalidate: number) {
  if (process.env.GITHUB_PAGES === "true") {
    return { headers: headers(), cache: "force-cache" as const };
  }
  return { headers: headers(), next: { revalidate } };
}

function normalizeRelease(release: GitHubRelease): StableRelease | null {
  if (!release || release.draft !== false || release.prerelease !== false ||
      !/^v\d+\.\d+\.\d+$/.test(release.tag_name) || !Array.isArray(release.assets)) return null;
  const version = release.tag_name.slice(1);
  const expected = `NexRoute-${version}-win-x64.zip`;
  const validAsset = (name: string) => {
    const matches = release.assets.filter(asset => asset?.name === name);
    if (matches.length !== 1) return null;
    const asset = matches[0];
    const expectedUrl = `${repositoryUrl}/releases/download/${release.tag_name}/${name}`;
    return asset.browser_download_url === expectedUrl && Number.isSafeInteger(asset.size) && asset.size > 0 ? asset : null;
  };
  const archive = validAsset(expected);
  const checksum = validAsset(`${expected}.sha256`);
  // The release contract from 0.7.4 includes four assets. Older releases are
  // retained in history but never offered as a current verified download.
  const [major, minor, patch] = version.split(".").map(Number);
  const modern = major > 0 || minor > 7 || (minor === 7 && patch >= 4);
  const evidence = modern ? validAsset(`NexRoute-${version}-validation.json`) && validAsset(`NexRoute-${version}-validation.md`) : true;
  return {
    tagName: release.tag_name,
    version,
    name: release.name || release.tag_name,
    publishedAt: release.published_at,
    htmlUrl: `${repositoryUrl}/releases/tag/${release.tag_name}`,
    body: release.body || "",
    archive: archive && checksum && evidence ? archive : null,
    checksum: archive && checksum && evidence ? checksum : null,
  };
}

export function normalizeStableReleases(data: unknown, limit = 10): StableRelease[] {
  if (!Array.isArray(data)) return [];
  return data.map(normalizeRelease).filter((release): release is StableRelease => release !== null).slice(0, Math.max(0, limit));
}

export async function getStableReleases(limit = 10): Promise<StableRelease[]> {
  try {
    const response = await fetch(
      `${API}/releases?per_page=${Math.min(100, Math.max(limit, 10))}`,
      requestOptions(900),
    );
    if (!response.ok) return [];
    return normalizeStableReleases(await response.json(), limit);
  } catch {
    return [];
  }
}

export async function getLatestStableRelease(): Promise<StableRelease | null> {
  try {
    const response = await fetch(`${API}/releases/latest`, requestOptions(900));
    if (!response.ok) return null;
    return normalizeRelease(await response.json());
  } catch {
    return null;
  }
}

export async function getRepositoryStats(): Promise<RepositoryStats> {
  try {
    const response = await fetch(API, requestOptions(3600));
    if (!response.ok) throw new Error("GitHub API unavailable");
    const data = (await response.json()) as {
      stargazers_count?: number;
      forks_count?: number;
      html_url?: string;
    };
    return {
      stars: typeof data.stargazers_count === "number" ? data.stargazers_count : null,
      forks: typeof data.forks_count === "number" ? data.forks_count : null,
      htmlUrl: data.html_url || repositoryUrl,
    };
  } catch {
    return { stars: null, forks: null, htmlUrl: repositoryUrl };
  }
}
