#!/usr/bin/env node
/**
 * Täyttää App Store Connectin luonnosversion tiedoilla kauppatiedot.json, arvostelu-en.txt ja kuvat/.
 *
 *   node store/asc.js              näyttää, mitä muuttuisi (vain luku)
 *   node store/asc.js --kirjoita   kirjoittaa luonnokseen ja liittää buildin
 *   --ilman-kuvia                 jättää kauppakuvat ennalleen
 *
 * Ei tee: ikärajaa, sisältöoikeuksia, App Privacya eikä lähetystä arvosteluun. Ne vaativat julkaisijan päätöksen.
 * Avain: ~/code/appstoreconnect.env, sitä ei koskaan tulosteta.
 */
const crypto = require('crypto'), fs = require('fs'), os = require('os'), path = require('path');
const { client } = require(path.join(os.homedir(), '.claude/skills/app-store-release/scripts/app-store-connect.js'));

const SOVELLUS = '6852781798', KIRJOITA = process.argv.includes('--kirjoita');
const lue = (n) => fs.readFileSync(path.join(__dirname, n), 'utf8');
const t = JSON.parse(lue('kauppatiedot.json'));
const versio = lue('../ios/Vaalikone/Versio.xcconfig');
const [, NUMERO] = versio.match(/MARKETING_VERSION = (\S+)/), [, BUILD] = versio.match(/CURRENT_PROJECT_VERSION = (\d+)/);
const KUVAT = path.join(__dirname, 'kuvat/fi/iphone-6.9');
const api = client();

async function tee(kuvaus, toiminto) {
  console.log(`${KIRJOITA ? 'kirjoitan' : 'muuttaisin'}: ${kuvaus}`);
  return KIRJOITA ? toiminto() : null;
}
const muuta = (type, id, attributes, relationships) => api.patch(`/v1/${type}/${id}`, { data: { type, id, attributes, relationships } });
const suhde = (type, id) => ({ data: { type, id } });

async function kuva(sarja, tiedosto) {
  const data = fs.readFileSync(tiedosto);
  const { data: k } = await api.post('/v1/appScreenshots', { data: { type: 'appScreenshots',
    attributes: { fileName: path.basename(tiedosto), fileSize: data.length }, relationships: { appScreenshotSet: suhde('appScreenshotSets', sarja) } } });
  for (const o of k.attributes.uploadOperations) {
    const r = await fetch(o.url, { method: o.method, headers: Object.fromEntries(o.requestHeaders.map((h) => [h.name, h.value])), body: data.subarray(o.offset, o.offset + o.length) });
    if (!r.ok) throw new Error(`${path.basename(tiedosto)}: ${r.status}`);
  }
  await muuta('appScreenshots', k.id, { uploaded: true, sourceFileChecksum: crypto.createHash('md5').update(data).digest('hex') });
  for (let i = 0; i < 90; i++) {
    const tila = (await api.get(`/v1/appScreenshots/${k.id}`)).data.attributes.assetDeliveryState?.state;
    if (tila === 'COMPLETE') return;
    if (tila === 'FAILED') break;
    await new Promise((r) => setTimeout(r, 4000));
  }
  throw new Error(`${path.basename(tiedosto)}: käsittely ei valmistunut`);
}

(async () => {
  const v = (await api.get(`/v1/apps/${SOVELLUS}/appStoreVersions?limit=5`)).data.find((x) => /PREPARE_FOR_SUBMISSION|REJECTED/.test(x.attributes.appStoreState));
  if (!v) throw new Error('Muokattavaa versiota ei ole.');
  await tee(`versio ${v.attributes.versionString} → ${NUMERO}, tekijänoikeus, julkaisu heti hyväksynnän jälkeen`, () =>
    muuta('appStoreVersions', v.id, { versionString: NUMERO, copyright: t.tekijanoikeus, releaseType: 'AFTER_APPROVAL' }));

  const vk = (await api.get(`/v1/appStoreVersions/${v.id}/appStoreVersionLocalizations`)).data.find((x) => x.attributes.locale === 'fi');
  await tee('kuvaus, avainsanat, mainosteksti ja tukisivu', () => muuta('appStoreVersionLocalizations', vk.id,
    { description: t.kuvaus.join('\n'), keywords: t.avainsanat, promotionalText: t.mainosteksti, supportUrl: t.tukisivu }));

  const info = (await api.get(`/v1/apps/${SOVELLUS}/appInfos`)).data.find((x) => x.attributes.state !== 'READY_FOR_DISTRIBUTION');
  const ik = (await api.get(`/v1/appInfos/${info.id}/appInfoLocalizations`)).data.find((x) => x.attributes.locale === 'fi');
  await tee('nimi, alaotsikko ja tietosuojaselosteen osoite', () => muuta('appInfoLocalizations', ik.id,
    { name: t.nimi, subtitle: t.alaotsikko, privacyPolicyUrl: t.tietosuojaseloste }));
  await tee(`luokat ${t.appStoreLuokat.join(', ')}`, () => muuta('appInfos', info.id, undefined,
    { primaryCategory: suhde('appCategories', t.appStoreLuokat[0]), secondaryCategory: suhde('appCategories', t.appStoreLuokat[1]) }));

  const yhteys = {};
  for (const r of fs.readFileSync(path.join(os.homedir(), 'code/appstoreconnect.env'), 'utf8').split('\n')) {
    const m = r.match(/^export ASC_REVIEW_(\w+)=["']?(.*?)["']?$/);
    if (m) yhteys[m[1]] = m[2];
  }
  const attributes = { contactFirstName: yhteys.FIRST_NAME, contactLastName: yhteys.LAST_NAME, contactEmail: yhteys.EMAIL, contactPhone: yhteys.PHONE,
    demoAccountRequired: false, notes: lue('arvostelu-en.txt') };
  if (Object.values(attributes).some((x) => x === undefined || x === '')) throw new Error('Arvostelun yhteystieto puuttuu.');
  const ar = (await api.get(`/v1/appStoreVersions/${v.id}/appStoreReviewDetail`)).data;
  await tee('arvostelun muistiinpanot ja yhteyshenkilö', () => ar ? muuta('appStoreReviewDetails', ar.id, attributes)
    : api.post('/v1/appStoreReviewDetails', { data: { type: 'appStoreReviewDetails', attributes, relationships: { appStoreVersion: suhde('appStoreVersions', v.id) } } }));

  // Hinta ja maat luodaan kerran, sen jälkeen niitä muutetaan vain App Store Connectissa
  const puuttuu = (polku) => api.get(polku).then(() => false, (e) => { if (/→ 404/.test(e.message)) return true; throw e; });
  if (await puuttuu(`/v1/appPriceSchedules/${SOVELLUS}/manualPrices`)) await tee('hinta: ilmainen', async () => {
    const hinta = (await api.get(`/v1/apps/${SOVELLUS}/appPricePoints?filter[territory]=FIN&limit=200`)).data.find((x) => Number(x.attributes.customerPrice) === 0);
    await api.post('/v1/appPriceSchedules', { data: { type: 'appPriceSchedules', relationships: { app: suhde('apps', SOVELLUS), baseTerritory: suhde('territories', 'FIN'),
      manualPrices: { data: [{ type: 'appPrices', id: '${hinta}' }] } } },
      included: [{ type: 'appPrices', id: '${hinta}', attributes: { startDate: null }, relationships: { appPricePoint: suhde('appPricePoints', hinta.id) } }] });
  });
  if (await puuttuu(`/v1/apps/${SOVELLUS}/appAvailabilityV2`)) await tee('saatavuus: kaikki maat paitsi Manner-Kiina, joka vaatii ICP-luvan', async () => {
    const maat = (await api.get('/v1/territories?limit=200')).data.map((x) => x.id);
    await api.post('/v2/appAvailabilities', { data: { type: 'appAvailabilities', attributes: { availableInNewTerritories: true },
      relationships: { app: suhde('apps', SOVELLUS), territoryAvailabilities: { data: maat.map((m) => ({ type: 'territoryAvailabilities', id: `\${${m}}` })) } } },
      included: maat.map((m) => ({ type: 'territoryAvailabilities', id: `\${${m}}`, attributes: { available: m !== 'CHN' }, relationships: { territory: suhde('territories', m) } })) });
  });

  const kuvat = fs.readdirSync(KUVAT).filter((f) => f.endsWith('.png')).sort();
  if (!process.argv.includes('--ilman-kuvia')) await tee(`${kuvat.length} kauppakuvaa`, async () => {
    const sarjat = (await api.get(`/v1/appStoreVersionLocalizations/${vk.id}/appScreenshotSets`)).data;
    let sarja = sarjat.find((s) => s.attributes.screenshotDisplayType === 'APP_IPHONE_67');
    if (sarja) for (const k of (await api.get(`/v1/appScreenshotSets/${sarja.id}/appScreenshots`)).data) await api.delete(`/v1/appScreenshots/${k.id}`);
    else sarja = (await api.post('/v1/appScreenshotSets', { data: { type: 'appScreenshotSets', attributes: { screenshotDisplayType: 'APP_IPHONE_67' },
      relationships: { appStoreVersionLocalization: suhde('appStoreVersionLocalizations', vk.id) } } })).data;
    for (const k of kuvat) await kuva(sarja.id, path.join(KUVAT, k));
  });

  const b = (await api.get(`/v1/builds?filter[app]=${SOVELLUS}&filter[version]=${BUILD}&filter[preReleaseVersion.version]=${NUMERO}`)).data[0];
  if (b?.attributes.processingState !== 'VALID') console.log(`build ${NUMERO} (${BUILD}): ${b?.attributes.processingState ?? 'ei ladattu'}, ei voi vielä liittää`);
  else await tee(`build ${NUMERO} (${BUILD})`, () => api.patch(`/v1/appStoreVersions/${v.id}/relationships/build`, suhde('builds', b.id)));
})().catch((e) => { console.error(e.message); process.exit(1); });
