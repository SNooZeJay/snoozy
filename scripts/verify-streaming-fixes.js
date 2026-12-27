// Live verification for the streaming/artwork fixes.
// Replicates the fixed Swift parsers (merged sectionList, agnostic
// thumbnails, track rows, discography merge, automix plan guard) against
// the real YouTube Music API and prints PASS/FAIL per check.
// Usage: node scripts/verify-streaming-fixes.js [artistName]
const UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1";
const ctx = { client: { clientName: "WEB_REMIX", clientVersion: "1.20241127.01.00", hl: "en", gl: "US" } };
const headers = { "Content-Type": "application/json", "User-Agent": UA, Origin: "https://music.youtube.com", Referer: "https://music.youtube.com/" };

let passed = 0, failed = 0;
function check(name, ok, detail = "") {
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? "  (" + detail + ")" : ""}`);
  ok ? passed++ : failed++;
}
async function post(path, body) {
  const r = await fetch(`https://music.youtube.com/youtubei/v1/${path}?prettyPrint=false`, { method: "POST", headers, body: JSON.stringify({ context: ctx, ...body }) });
  return await r.json();
}
function find(obj, key) {
  if (!obj || typeof obj !== "object") return null;
  if (obj[key]) return obj[key];
  for (const v of Object.values(obj)) { const f = find(v, key); if (f) return f; }
  return null;
}
function findAll(obj, key, out = []) {
  if (!obj || typeof obj !== "object") return out;
  if (obj[key]) out.push(obj[key]);
  for (const v of Object.values(obj)) findAll(v, key, out);
  return out;
}
function runsText(obj) { return (obj?.runs || []).map(r => r.text).join("") || obj?.simpleText || ""; }
// Fixed sectionList: tab content + secondaryContents.
function sectionList(root) {
  const out = [];
  const tabs = find(root, "tabs");
  const tabContent = Array.isArray(tabs) ? tabs[0]?.tabRenderer?.content : null;
  if (tabContent?.sectionListRenderer?.contents) out.push(...tabContent.sectionListRenderer.contents);
  const secondary = find(root, "secondaryContents");
  if (secondary?.sectionListRenderer?.contents) out.push(...secondary.sectionListRenderer.contents);
  return out;
}
// Fixed thumbnailURL: any wrapper, widest entry.
function thumbnailURL(obj) {
  const found = [];
  (function walk(node) {
    if (!node || typeof node !== "object") return;
    if (Array.isArray(node.thumbnails)) {
      for (const t of node.thumbnails) if (t.url) found.push({ url: t.url, width: t.width || 0 });
    }
    for (const v of Object.values(node)) walk(v);
  })(obj);
  if (!found.length) return null;
  const widest = found.reduce((a, b) => (b.width > a.width ? b : a));
  return widest.width > 0 ? widest.url : found[found.length - 1].url;
}
function flexText(col) {
  const runs = col?.musicResponsiveListItemFlexColumnRenderer?.text?.runs;
  if (!Array.isArray(runs)) return null;
  const joined = runs.map(r => r.text).filter(Boolean).join("").trim();
  return joined || null;
}
function trackCount(root) {
  let n = 0;
  const seen = new Set();
  for (const sec of sectionList(root)) {
    for (const value of Object.values(sec)) {
      if (!value || typeof value !== "object" || !Array.isArray(value.contents)) continue;
      for (const item of value.contents) {
        const row = item.musicResponsiveListItemRenderer;
        const vid = row?.playlistItemData?.videoId;
        if (vid && flexText(row.flexColumns?.[0]) && !seen.has(vid)) { seen.add(vid); n++; }
      }
    }
  }
  return n;
}
async function artworkOk(url) {
  if (!url) return false;
  try {
    const r = await fetch(url, { headers: { "User-Agent": UA, Range: "bytes=0-1023" }, redirect: "follow" });
    const ct = r.headers.get("content-type") || "";
    await r.arrayBuffer();
    return r.status >= 200 && r.status < 300 && ct.startsWith("image/");
  } catch { return false; }
}
// Automix replica (fixed plan guard).
function automixPlan(currentDuration, nextDuration, crossfade, gapless) {
  if (!Number.isFinite(currentDuration) || currentDuration <= 0) return null;
  let overlap = gapless ? 0.08 : Math.min(12, Math.max(0, crossfade));
  if (!(overlap > 0)) return null;
  const known = [currentDuration, nextDuration].filter(d => Number.isFinite(d) && d > 0);
  if (known.length) {
    const capped = Math.min(overlap, Math.min(...known) * 0.4);
    overlap = capped >= 0.02 ? capped : 0;
  }
  return overlap > 0 ? { overlap } : null;
}

const artist = process.argv[2] || "daine";
console.log(`Verifying fixes against live API for artist: ${artist}\n`);

const search = await post("search", { query: artist });
const browseId = find(find(search, "musicCardShelfRenderer"), "browseEndpoint")?.browseId;
check("artist resolvable", Boolean(browseId), browseId || "");
const artistBrowse = await post("browse", { browseId });
const secs = sectionList(artistBrowse);
let topSongs = 0, albums = [], singles = [], related = [], playlists = [];
const seenAlbum = new Set();
for (const sec of secs) {
  const shelf = sec.musicShelfRenderer;
  if (shelf) topSongs += (shelf.contents || []).filter(it => it.musicResponsiveListItemRenderer?.playlistItemData?.videoId).length;
  const carousel = sec.musicCarouselShelfRenderer;
  if (!carousel) continue;
  const title = runsText(find(carousel.header, "title"));
  for (const item of carousel.contents || []) {
    const row = item.musicTwoRowItemRenderer;
    if (!row) continue;
    const bid = find(row, "browseEndpoint")?.browseId || "";
    const art = thumbnailURL(row.thumbnailRenderer || row.thumbnail);
    if (bid.startsWith("MPRE") && !seenAlbum.has(bid)) {
      seenAlbum.add(bid);
      const entry = { title: runsText(row.title), id: bid, art };
      (title.toLowerCase().includes("single") ? singles : albums).push(entry);
    } else if (bid.startsWith("UC")) {
      related.push({ name: runsText(row.title), art });
    } else if (bid.startsWith("VL")) {
      playlists.push({ title: runsText(row.title), id: bid, art });
    }
  }
}
check("top songs parsed", topSongs > 0, `${topSongs} songs`);
check("albums shelf has artwork urls", albums.length > 0 && albums.slice(0, 3).every(a => a.art), `${albums.length} albums`);
check("singles shelf has artwork urls", singles.length > 0 && singles.slice(0, 3).every(a => a.art), `${singles.length} singles`);
check("related artists have artwork urls", related.length > 0 && related.slice(0, 3).every(a => a.art), `${related.length} artists`);
if (albums[0]) check("album artwork fetches as image", await artworkOk(albums[0].art), albums[0].title);
if (related[0]) check("related artist artwork fetches as image", await artworkOk(related[0].art), related[0].name);
check("playlists parsed with artwork urls", playlists.length === 0 || playlists.slice(0, 3).every(p => p.art), `${playlists.length} playlists`);
if (playlists[0]) {
  const plRoot = await post("browse", { browseId: playlists[0].id });
  check(`playlist tracklist loads: ${playlists[0].title}`, trackCount(plRoot) > 0, `${trackCount(plRoot)} tracks`);
}

for (const target of [albums[0], singles[0]].filter(Boolean)) {
  const albumRoot = await post("browse", { browseId: target.id });
  const n = trackCount(albumRoot);
  check(`tracklist loads: ${target.title}`, n > 0, `${n} tracks (${target.id})`);
}

check("automix: no plan when current duration unknown", automixPlan(0, 200, 6, false) === null && automixPlan(0, 0, 0, true) === null);
check("automix: plan exists when current duration known", automixPlan(180, 0, 6, false) !== null);

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
