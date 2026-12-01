/**
 * Script batch multi-API para buscar IMAGENS REAIS DOS LOCAIS e validar/refinar
 * latitude e longitude dos ativos de CT&I:
 *
 *   Imagens dos locais (somente fontes georreferenciadas / de locais reais):
 *     1. Google Places API (New) Photos     [GOOGLE_MAPS_API_KEY - com locationBias]
 *     2. Foursquare Places API v3 Photos    [FOURSQUARE_API_KEY]
 *     3. Wikimedia Commons Geosearch (150m) [gratuito, fotos tiradas na coordenada exata]
 *
 *   Coordenadas (validação cruzada):
 *     1. Google Places API (New)
 *     2. Foursquare Places API v3
 *     3. Nominatim (OpenStreetMap)
 *     4. Photon (Komoot / OSM)
 *
 *   Flags úteis:
 *     --dry-run            Simula sem gravar no Storage/banco
 *     --limit=N            Processa apenas os N primeiros ativos
 *     --overwrite-images   Substitui imagem_url mesmo de ativos que já possuem imagem
 *     --update-coords      Atualiza latitude/longitude no banco quando houver nova coordenada
 *     --clear-images       Limpa imagem_url no banco dos ativos antes de rodar (útil para remover fotos antigas)
 */

import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';
import sharp from 'sharp';
import { createClient } from '@supabase/supabase-js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT_DIR = path.resolve(__dirname, '..');

function loadEnvFile() {
  const envPath = path.join(ROOT_DIR, '.env');
  if (!fs.existsSync(envPath)) return;
  const lines = fs.readFileSync(envPath, 'utf8').split(/\r?\n/);
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    const eqIdx = trimmed.indexOf('=');
    if (eqIdx === -1) continue;
    const key = trimmed.slice(0, eqIdx).trim();
    const val = trimmed.slice(eqIdx + 1).trim().replace(/^["']|["']$/g, '');
    if (!process.env[key]) process.env[key] = val;
  }
}

loadEnvFile();

const args = process.argv.slice(2);
const isDryRun = args.includes('--dry-run');
const shouldUpdateCoords = args.includes('--update-coords');
const shouldClearImages = args.includes('--clear-images');
const onlyMissingImages = !args.includes('--overwrite-images');
const limitArg = args.find((a) => a.startsWith('--limit='));
const limit = limitArg ? Number(limitArg.split('=')[1]) : null;

let GOOGLE_API_KEY = process.env.GOOGLE_MAPS_API_KEY || '';
let FOURSQUARE_API_KEY = process.env.FOURSQUARE_API_KEY || '';
let MAPILLARY_TOKEN = process.env.MAPILLARY_ACCESS_TOKEN || '';
const SUPABASE_URL = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL || 'https://vicaqpcluxkwbbbwdpkg.supabase.co';
const DEFAULT_ANON_KEY = 'sb_publishable_jpW0W_VeeQXuHJ0XoKJwMg_FNiwdmzE';
const SUPABASE_KEY = isDryRun
  ? (process.env.VITE_SUPABASE_ANON_KEY || DEFAULT_ANON_KEY)
  : (process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.VITE_SUPABASE_ANON_KEY || DEFAULT_ANON_KEY);

if (!isDryRun && !process.env.SUPABASE_SERVICE_ROLE_KEY) {
  console.error('Erro: defina SUPABASE_SERVICE_ROLE_KEY no .env para gravar no Storage e atualizar ativos_cti (ou use --dry-run).');
  process.exit(1);
}

const supabase = createClient(SUPABASE_URL, SUPABASE_KEY);
const BUCKET = 'ativos-imagens';
const USER_AGENT = 'TerritoriosSECTI-Bahia/1.0 (enriquecimento-dados-cti)';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function isInsideBahia(lat, lng) {
  return (
    lat != null &&
    lng != null &&
    !Number.isNaN(Number(lat)) &&
    !Number.isNaN(Number(lng)) &&
    Number(lat) >= -18.5 &&
    Number(lat) <= -8.4 &&
    Number(lng) >= -46.8 &&
    Number(lng) <= -37.2
  );
}

function haversineMeters(lat1, lon1, lat2, lon2) {
  if ([lat1, lon1, lat2, lon2].some((v) => v == null || Number.isNaN(Number(v)))) return null;
  const R = 6371000;
  const toRad = (d) => (Number(d) * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return Math.round(2 * R * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a)));
}

async function fetchJsonWithStatus(url, options = {}, timeoutMs = 8000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, { ...options, signal: controller.signal });
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch { /* ignore */ }
    return { ok: res.ok, status: res.status, json, text };
  } catch (err) {
    return { ok: false, status: 0, json: null, text: err.message };
  } finally {
    clearTimeout(timer);
  }
}

// 1. Google Places API (New) com locationBias na coordenada atual
async function queryGooglePlaces(query, ativo) {
  if (!GOOGLE_API_KEY) return null;
  const body = {
    textQuery: query,
    languageCode: 'pt-BR',
    regionCode: 'BR',
    maxResultCount: 1,
  };
  if (isInsideBahia(ativo.latitude, ativo.longitude)) {
    body.locationBias = {
      circle: {
        center: { latitude: Number(ativo.latitude), longitude: Number(ativo.longitude) },
        radius: 15000.0,
      },
    };
  }

  const res = await fetchJsonWithStatus('https://places.googleapis.com/v1/places:searchText', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Goog-Api-Key': GOOGLE_API_KEY,
      'X-Goog-FieldMask': 'places.id,places.displayName,places.formattedAddress,places.location,places.photos',
    },
    body: JSON.stringify(body),
  });

  if (!res.ok) {
    if (res.status === 400 || res.status === 401 || res.status === 403) {
      const msg = res.json?.error?.message || res.text.slice(0, 180);
      console.error(`\n[Google Places DESATIVADO] HTTP ${res.status}: ${msg}\n`);
      GOOGLE_API_KEY = '';
    }
    return null;
  }

  const place = res.json?.places?.[0];
  if (!place) return null;
  const photoName = place.photos?.[0]?.name || null;
  return {
    source: 'google_places',
    name: place.displayName?.text || null,
    address: place.formattedAddress || null,
    lat: place.location?.latitude ?? null,
    lng: place.location?.longitude ?? null,
    imageUrl: photoName ? `https://places.googleapis.com/v1/${photoName}/media?maxWidthPx=1200&key=${GOOGLE_API_KEY}` : null,
  };
}

// 2. Foursquare Places API v3
async function queryFoursquare(ativo) {
  if (!FOURSQUARE_API_KEY) return null;
  const params = new URLSearchParams({
    query: ativo.nome_ativo,
    limit: '1',
    fields: 'fsq_id,name,location,geocodes,photos',
  });
  if (isInsideBahia(ativo.latitude, ativo.longitude)) {
    params.set('ll', `${ativo.latitude},${ativo.longitude}`);
    params.set('radius', '15000');
  } else {
    params.set('near', `${ativo.municipio || 'Salvador'}, BA, Brazil`);
  }

  const res = await fetchJsonWithStatus(`https://api.foursquare.com/v3/places/search?${params.toString()}`, {
    headers: { Authorization: FOURSQUARE_API_KEY, Accept: 'application/json' },
  });

  if (!res.ok) {
    if (res.status === 401 || res.status === 403) {
      console.error(`\n[Foursquare DESATIVADO] HTTP ${res.status}: verifique FOURSQUARE_API_KEY.\n`);
      FOURSQUARE_API_KEY = '';
    }
    return null;
  }

  const place = res.json?.results?.[0];
  if (!place) return null;
  const photo = place.photos?.[0];
  return {
    source: 'foursquare',
    name: place.name || null,
    address: place.location?.formatted_address || null,
    lat: place.geocodes?.main?.latitude ?? null,
    lng: place.geocodes?.main?.longitude ?? null,
    imageUrl: photo ? `${photo.prefix}1200x900${photo.suffix}` : null,
  };
}

// 3. Google Street View Static API (fallback por coordenada exata quando não há foto no Places)
async function queryGoogleStreetView(lat, lng) {
  if (!GOOGLE_API_KEY || !isInsideBahia(lat, lng)) return null;
  const metaParams = new URLSearchParams({
    location: `${lat},${lng}`,
    source: 'outdoor',
    key: GOOGLE_API_KEY,
  });
  const meta = await fetchJsonWithStatus(
    `https://maps.googleapis.com/maps/api/streetview/metadata?${metaParams.toString()}`
  );
  if (!meta.ok || meta.json?.status !== 'OK') return null;

  const imgParams = new URLSearchParams({
    size: '1200x800',
    location: `${lat},${lng}`,
    source: 'outdoor',
    key: GOOGLE_API_KEY,
  });
  return {
    source: 'google_streetview',
    imageUrl: `https://maps.googleapis.com/maps/api/streetview?${imgParams.toString()}`,
  };
}

// 3.5 Mapillary Graph API v4 (fotos em nível de rua perto da coordenada exata)
async function queryMapillary(lat, lng) {
  if (!MAPILLARY_TOKEN || !isInsideBahia(lat, lng)) return null;
  const latNum = Number(lat);
  const lngNum = Number(lng);

  for (const delta of [0.002, 0.0045]) {
    const bbox = [
      (lngNum - delta).toFixed(6),
      (latNum - delta).toFixed(6),
      (lngNum + delta).toFixed(6),
      (latNum + delta).toFixed(6),
    ].join(',');

    const params = new URLSearchParams({
      access_token: MAPILLARY_TOKEN,
      fields: 'id,thumb_1024_url,thumb_2048_url,computed_geometry,is_pano',
      bbox,
      limit: '5',
    });

    const res = await fetchJsonWithStatus(`https://graph.mapillary.com/images?${params.toString()}`);
    if (!res.ok) {
      if (res.status === 400 || res.status === 401 || res.status === 403) {
        const msg = res.json?.error?.message || res.text.slice(0, 180);
        console.error(`\n[Mapillary DESATIVADO] HTTP ${res.status}: ${msg}\n`);
        MAPILLARY_TOKEN = '';
      }
      return null;
    }

    const items = (res.json?.data || []).filter((img) => img.thumb_1024_url || img.thumb_2048_url);
    if (items.length === 0) continue;

    // Prefere fotos não panorâmicas e mais próximas da coordenada do ativo
    items.sort((a, b) => {
      const panoDiff = Number(Boolean(a.is_pano)) - Number(Boolean(b.is_pano));
      if (panoDiff !== 0) return panoDiff;
      const [aLng, aLat] = a.computed_geometry?.coordinates || [lngNum, latNum];
      const [bLng, bLat] = b.computed_geometry?.coordinates || [lngNum, latNum];
      return (haversineMeters(latNum, lngNum, aLat, aLng) ?? 99999) - (haversineMeters(latNum, lngNum, bLat, bLng) ?? 99999);
    });

    const best = items[0];
    return {
      source: 'mapillary',
      imageUrl: best.thumb_1024_url || best.thumb_2048_url,
      imageId: best.id,
    };
  }
  return null;
}

// 4. Wikimedia Commons Geosearch (somente fotos georreferenciadas num raio de 150m da coordenada exata)
async function queryWikimediaGeosearch(ativo) {
  if (!isInsideBahia(ativo.latitude, ativo.longitude)) return null;
  const params = new URLSearchParams({
    action: 'query',
    list: 'geosearch',
    gsnamespace: '6',
    gscoord: `${ativo.latitude}|${ativo.longitude}`,
    gsradius: '150',
    gslimit: '3',
    format: 'json',
    origin: '*',
  });
  const geo = await fetchJsonWithStatus(`https://commons.wikimedia.org/w/api.php?${params.toString()}`, {
    headers: { 'User-Agent': USER_AGENT },
  });
  const hits = geo.json?.query?.geosearch || [];
  if (hits.length === 0) return null;

  const titles = hits.map((h) => h.title).join('|');
  const infoParams = new URLSearchParams({
    action: 'query',
    titles,
    prop: 'imageinfo',
    iiprop: 'url|mime',
    iiurlwidth: '1200',
    format: 'json',
    origin: '*',
  });
  const info = await fetchJsonWithStatus(`https://commons.wikimedia.org/w/api.php?${infoParams.toString()}`, {
    headers: { 'User-Agent': USER_AGENT },
  });
  const pages = Object.values(info.json?.query?.pages || {});
  for (const p of pages) {
    const ii = p?.imageinfo?.[0];
    if (ii?.mime?.startsWith('image/') && (ii.thumburl || ii.url)) {
      return { source: 'wikimedia_geo', imageUrl: ii.thumburl || ii.url, title: p.title };
    }
  }
  return null;
}

// 5. Esri World Imagery (tile XYZ zoom 17 + recorte centralizado na coordenada exata, sem chave)
function latLngToTileFrac(lat, lng, z) {
  const latRad = (Number(lat) * Math.PI) / 180;
  const n = Math.pow(2, z);
  const x = ((Number(lng) + 180) / 360) * n;
  const y = ((1 - Math.log(Math.tan(latRad) + 1 / Math.cos(latRad)) / Math.PI) / 2) * n;
  return { x, y };
}

function queryEsriWorldImagery(lat, lng) {
  if (!isInsideBahia(lat, lng)) return null;
  const z = 17;
  const { x, y } = latLngToTileFrac(lat, lng, z);
  const tx = Math.floor(x);
  const ty = Math.floor(y);
  return {
    source: 'esri_world_imagery',
    lat: Number(lat),
    lng: Number(lng),
    imageUrl: `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${z}/${ty}/${tx}`,
  };
}

async function downloadEsriCenteredWebp(lat, lng, z = 17) {
  const { x, y } = latLngToTileFrac(lat, lng, z);
  const centerTileX = Math.floor(x);
  const centerTileY = Math.floor(y);
  const pxInTileX = Math.round((x - centerTileX) * 256);
  const pxInTileY = Math.round((y - centerTileY) * 256);

  const offsets = [-1, 0, 1];
  const tileJobs = [];
  for (const dy of offsets) {
    for (const dx of offsets) {
      const tx = centerTileX + dx;
      const ty = centerTileY + dy;
      const url = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${z}/${ty}/${tx}`;
      tileJobs.push(
        fetch(url, { headers: { 'User-Agent': USER_AGENT } })
          .then(async (r) => {
            if (!r.ok) throw new Error(`Esri tile HTTP ${r.status}`);
            return {
              input: Buffer.from(await r.arrayBuffer()),
              left: (dx + 1) * 256,
              top: (dy + 1) * 256,
            };
          })
      );
    }
  }

  const composites = await Promise.all(tileJobs);
  const cropW = 512;
  const cropH = 340;
  const absCenterX = 256 + pxInTileX;
  const absCenterY = 256 + pxInTileY;
  const left = Math.max(0, Math.min(768 - cropW, absCenterX - Math.floor(cropW / 2)));
  const top = Math.max(0, Math.min(768 - cropH, absCenterY - Math.floor(cropH / 2)));

  return await sharp({
    create: { width: 768, height: 768, channels: 3, background: { r: 15, g: 23, b: 42 } },
  })
    .composite(composites)
    .extract({ left, top, width: cropW, height: cropH })
    .resize({ width: 960, height: 638, kernel: sharp.kernel.lanczos3 })
    .webp({ quality: 82 })
    .toBuffer();
}

// 6. Nominatim (OpenStreetMap)
async function queryNominatim(query) {
  const params = new URLSearchParams({
    q: query,
    format: 'jsonv2',
    limit: '1',
    countrycodes: 'br',
    viewbox: '-46.8,-8.4,-37.2,-18.5',
    bounded: '1',
  });
  const res = await fetchJsonWithStatus(`https://nominatim.openstreetmap.org/search?${params.toString()}`, {
    headers: { 'User-Agent': USER_AGENT, 'Accept-Language': 'pt-BR' },
  });
  const hit = Array.isArray(res.json) ? res.json[0] : null;
  if (!hit) return null;
  const lat = Number(hit.lat);
  const lng = Number(hit.lon);
  if (!isInsideBahia(lat, lng)) return null;
  return { source: 'nominatim', name: hit.display_name || null, lat, lng };
}

// 5. Photon (Komoot / OSM)
async function queryPhoton(query) {
  const params = new URLSearchParams({ q: query, limit: '3', lat: '-12.97', lon: '-38.50' });
  const res = await fetchJsonWithStatus(`https://photon.komoot.io/api/?${params.toString()}`, {
    headers: { 'User-Agent': USER_AGENT },
  });
  const features = res.json?.features || [];
  for (const f of features) {
    const [lng, lat] = f.geometry?.coordinates || [];
    if (isInsideBahia(lat, lng)) {
      return { source: 'photon', name: f.properties?.name || f.properties?.city || null, lat: Number(lat), lng: Number(lng) };
    }
  }
  return null;
}

function chooseBestCoords(currentLat, currentLng, candidates) {
  const valid = candidates.filter((c) => c && isInsideBahia(c.lat, c.lng));
  if (valid.length === 0) return { lat: currentLat, lng: currentLng, source: 'database_existing', confidence: 'none' };

  for (let i = 0; i < valid.length; i++) {
    for (let j = i + 1; j < valid.length; j++) {
      const d = haversineMeters(valid[i].lat, valid[i].lng, valid[j].lat, valid[j].lng);
      if (d != null && d <= 500) {
        return { lat: valid[i].lat, lng: valid[i].lng, source: `${valid[i].source}+${valid[j].source}`, confidence: 'high' };
      }
    }
  }

  return { lat: valid[0].lat, lng: valid[0].lng, source: valid[0].source, confidence: 'single' };
}

async function downloadAndOptimizeImage(url) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 10000);
  try {
    const res = await fetch(url, { headers: { 'User-Agent': USER_AGENT }, signal: controller.signal });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const contentType = res.headers.get('content-type') || '';
    if (!contentType.startsWith('image/')) throw new Error(`Conteúdo não é imagem (${contentType})`);
    const inputBuffer = Buffer.from(await res.arrayBuffer());
    if (inputBuffer.length < 2048) throw new Error('Imagem muito pequena (< 2 KB)');
    return await sharp(inputBuffer)
      .rotate()
      .resize({ width: 1200, withoutEnlargement: true })
      .webp({ quality: 80 })
      .toBuffer();
  } finally {
    clearTimeout(timer);
  }
}

async function run() {
  console.log('=== ENRIQUECIMENTO DE ATIVOS CT&I (SOMENTE FOTOS DE LOCAIS) ===');
  console.log(`Google Places      : ${GOOGLE_API_KEY ? 'ATIVO' : 'inativo (sem GOOGLE_MAPS_API_KEY)'}`);
  console.log(`Foursquare         : ${FOURSQUARE_API_KEY ? 'ATIVO' : 'inativo (sem FOURSQUARE_API_KEY)'}`);
  console.log(`Mapillary v4       : ${MAPILLARY_TOKEN ? 'ATIVO' : 'inativo (sem MAPILLARY_ACCESS_TOKEN)'}`);
  console.log(`Wikimedia Geosearch: ATIVO (raio 150m da coordenada exata)`);
  console.log(`Esri World Imagery : ATIVO (fallback aéreo/satélite sem chave)`);
  console.log(`Nominatim + Photon : ATIVO (validação de coordenadas)\n`);

  if (shouldClearImages && !isDryRun) {
    console.log('Limpando imagem_url existente em public.ativos_cti...');
    const { error: clearErr } = await supabase.from('ativos_cti').update({ imagem_url: null }).not('imagem_url', 'is', null);
    if (clearErr) {
      console.error('Erro ao limpar imagem_url:', clearErr.message);
      process.exit(1);
    }
  }

  const { data: ativos, error } = await supabase
    .from('lista_ativos_cti')
    .select('id_ativo, nome_ativo, sigla, municipio, latitude, longitude, imagem_url')
    .order('id_ativo', { ascending: true });

  if (error) {
    console.error('Erro ao buscar lista_ativos_cti:', error.message);
    process.exit(1);
  }

  const targets = limit ? ativos.slice(0, limit) : ativos;
  const report = [];

  for (const ativo of targets) {
    const query = `${ativo.nome_ativo}, ${ativo.municipio || ''}, Bahia, Brasil`;
    try {
      const [googleRes, fsqRes, nomRes, photonRes] = await Promise.all([
        queryGooglePlaces(query, ativo),
        queryFoursquare(ativo),
        queryNominatim(query),
        queryPhoton(`${ativo.nome_ativo} ${ativo.municipio || ''} Bahia`),
      ]);

      const bestCoords = chooseBestCoords(ativo.latitude, ativo.longitude, [googleRes, fsqRes, nomRes, photonRes]);
      const diffMeters = haversineMeters(ativo.latitude, ativo.longitude, bestCoords.lat, bestCoords.lng);

      const streetViewRes = !googleRes?.imageUrl && !fsqRes?.imageUrl
        ? await queryGoogleStreetView(bestCoords.lat, bestCoords.lng)
        : null;

      const mapillaryRes = !googleRes?.imageUrl && !fsqRes?.imageUrl && !streetViewRes?.imageUrl
        ? await queryMapillary(bestCoords.lat, bestCoords.lng)
        : null;

      const wikiGeoRes = !googleRes?.imageUrl && !fsqRes?.imageUrl && !streetViewRes?.imageUrl && !mapillaryRes?.imageUrl
        ? await queryWikimediaGeosearch(ativo)
        : null;

      const esriRes = !googleRes?.imageUrl && !fsqRes?.imageUrl && !streetViewRes?.imageUrl && !mapillaryRes?.imageUrl && !wikiGeoRes?.imageUrl
        ? queryEsriWorldImagery(bestCoords.lat, bestCoords.lng)
        : null;

      const imageCandidate =
        (googleRes?.imageUrl && { source: 'google_places', url: googleRes.imageUrl }) ||
        (fsqRes?.imageUrl && { source: 'foursquare', url: fsqRes.imageUrl }) ||
        (streetViewRes?.imageUrl && { source: 'google_streetview', url: streetViewRes.imageUrl }) ||
        (mapillaryRes?.imageUrl && { source: 'mapillary', url: mapillaryRes.imageUrl }) ||
        (wikiGeoRes?.imageUrl && { source: 'wikimedia_geo', url: wikiGeoRes.imageUrl }) ||
        (esriRes?.imageUrl && { source: 'esri_world_imagery', url: esriRes.imageUrl }) ||
        null;

      let finalImageUrl = shouldClearImages ? null : (ativo.imagem_url || null);
      let imageStatus = finalImageUrl ? 'kept_existing' : 'not_found';

      if (imageCandidate && (!finalImageUrl || !onlyMissingImages)) {
        if (isDryRun) {
          finalImageUrl = `[dry-run:${imageCandidate.source}] ${imageCandidate.url}`;
          imageStatus = `dry_run_${imageCandidate.source}`;
        } else {
          try {
            const webpBuffer = imageCandidate.source === 'esri_world_imagery'
              ? await downloadEsriCenteredWebp(bestCoords.lat, bestCoords.lng)
              : await downloadAndOptimizeImage(imageCandidate.url);
            const storagePath = `${ativo.id_ativo}.webp`;
            const { error: uploadErr } = await supabase.storage
              .from(BUCKET)
              .upload(storagePath, webpBuffer, { contentType: 'image/webp', upsert: true });
            if (uploadErr) throw uploadErr;
            const { data: pub } = supabase.storage.from(BUCKET).getPublicUrl(storagePath);
            finalImageUrl = pub.publicUrl;
            imageStatus = `uploaded_${imageCandidate.source}`;
          } catch (imgErr) {
            imageStatus = `image_error_${imageCandidate.source}: ${imgErr.message}`;
          }
        }
      }

      if (!isDryRun) {
        const updatePayload = {};
        if (finalImageUrl && finalImageUrl !== ativo.imagem_url) updatePayload.imagem_url = finalImageUrl;
        if (shouldUpdateCoords && bestCoords.confidence !== 'none') {
          updatePayload.latitude = bestCoords.lat;
          updatePayload.longitude = bestCoords.lng;
        }
        if (Object.keys(updatePayload).length > 0) {
          const { error: updErr } = await supabase
            .from('ativos_cti')
            .update(updatePayload)
            .eq('id_ativo', ativo.id_ativo);
          if (updErr) throw updErr;
        }
      }

      console.log(
        `[#${ativo.id_ativo}] ${ativo.nome_ativo} | coords=${bestCoords.source} (${bestCoords.confidence}, diff=${diffMeters ?? '?'}m) | img=${imageStatus}`
      );

      report.push({
        id_ativo: ativo.id_ativo,
        nome_ativo: ativo.nome_ativo,
        municipio: ativo.municipio,
        old_lat: ativo.latitude,
        old_lng: ativo.longitude,
        recommended_lat: bestCoords.lat,
        recommended_lng: bestCoords.lng,
        coord_source: bestCoords.source,
        coord_confidence: bestCoords.confidence,
        distance_meters: diffMeters,
        image_status: imageStatus,
        imagem_url: finalImageUrl,
      });
    } catch (err) {
      console.error(`[ERR] #${ativo.id_ativo} ${ativo.nome_ativo}:`, err.message);
      report.push({ id_ativo: ativo.id_ativo, nome_ativo: ativo.nome_ativo, status: 'error', error: err.message });
    }

    await sleep(1050);
  }

  const reportPath = path.join(ROOT_DIR, 'ativos_enrichment_report.json');
  fs.writeFileSync(reportPath, JSON.stringify(report, null, 2), 'utf8');
  console.log(`\nConcluído! Relatório salvo em ${reportPath}`);
}

run();
