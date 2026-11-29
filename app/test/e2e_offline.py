# Test de bout en bout « mode avion » : vraie application construite, vrai Chrome,
# réseau coupé. Les données hors ligne sont scellées dans le navigateur avec le
# même format que l'application (clé non exportable générée dans la page).
import asyncio, json, sys
from playwright.async_api import async_playwright

BASE = "http://localhost:4173"
UID = "a9000000-0000-4000-8000-000000000001"

SEED = """
async ({uid, savedAt, card, missions}) => {
  const open = () => new Promise((res, rej) => { const r = indexedDB.open('wesha-offline', 1);
    r.onupgradeneeded = () => { r.result.createObjectStore('kv'); r.result.createObjectStore('keys'); };
    r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); });
  const db = await open();
  const put = (store, k, v) => new Promise((res, rej) => { const t = db.transaction(store, 'readwrite');
    t.objectStore(store).put(v, k); t.oncomplete = res; t.onerror = () => rej(t.error); });
  const get = (store, k) => new Promise((res) => { const q = db.transaction(store).objectStore(store).get(k); q.onsuccess = () => res(q.result); });
  let key = await get('keys', 'main');
  if (!key) { key = await crypto.subtle.generateKey({name:'AES-GCM', length:256}, false, ['encrypt','decrypt']); await put('keys', 'main', key); }
  const enc = new TextEncoder();
  const seal = async (name, data, days) => {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const ct = new Uint8Array(await crypto.subtle.encrypt({name:'AES-GCM', iv, additionalData: enc.encode(uid + '|' + name)}, key, enc.encode(JSON.stringify(data))));
    await put('kv', 'snap:' + name, {v:1, userId: uid, savedAt, maxAgeMs: days*86400000, iv:[...iv], ct:[...ct]});
  };
  await seal('btp', [card], 30);
  await seal('missions', missions, 7);
  return true;
}
"""

async def main():
    results = []
    def ok(cond, msg):
        results.append((bool(cond), msg)); print(("OK  " if cond else "ÉCHEC ") + msg)
    async with async_playwright() as p:
        b = await p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        ctx = await b.new_context()
        page = await ctx.new_page()
        # Session locale (comme après une connexion), jamais envoyée : le réseau sera coupé
        session = {"access_token": "x.y.z", "token_type": "bearer", "expires_in": 3600, "expires_at": 4102444800,
                   "refresh_token": "r", "user": {"id": UID, "email": "tech@a.test", "aud": "authenticated", "role": "authenticated"}}
        await page.goto(BASE + "/app/", wait_until="load")
        await page.evaluate("s => localStorage.setItem('wesha-auth', JSON.stringify(s))", session)
        await page.wait_for_timeout(1500)  # service worker installé
        sw = await page.evaluate("navigator.serviceWorker.getRegistration('/app/').then(r => !!r)")
        ok(sw, "le service worker de l'application est installé")
        await page.reload(wait_until="load"); await page.wait_for_timeout(800)  # contrôlé par le service worker
        saved = 1764396000000  # 29/11/2025 06:00 UTC — copie volontairement ancienne de quelques jours
        import time; saved = int(time.time()*1000) - 26*3600*1000
        card = {"card_number": "BTP-777-ABC", "expires_on": "2030-12-31", "status": "verifiee", "verified_at": "2026-11-20T10:00:00Z", "verification_note": None}
        missions = {"missions": [{"id": "m1", "title": "Pose portes palières", "site_id": "s1", "date": "2026-11-30", "start_time": "08:00:00", "status": "planifie"}],
                    "sites": [{"id": "s1", "name": "Résidence Test", "address": "12 rue des Tilleuls", "postal_code": "75011", "city": "Paris",
                               "latitude": 48.86, "longitude": 2.38, "access_notes": "Portail gris rue arrière", "parking_notes": None,
                               "delivery_notes": None, "hours": "7 h 30 – 17 h", "amenities": None, "safety_notes": "Casque obligatoire", "contacts": None}]}
        await page.evaluate(SEED, {"uid": UID, "savedAt": saved, "card": card, "missions": missions})

        # ===== MODE AVION =====
        await ctx.set_offline(True)
        await page.goto(BASE + "/app/#/hors-ligne", wait_until="load")
        await page.wait_for_timeout(1500)
        txt = await page.inner_text("body")
        ok("Sur ce téléphone" in txt, "mode avion : l'application s'ouvre quand même")
        ok("Hors connexion" in txt and "Rien de ce que vous voyez ici n’est actualisé" in txt, "mode avion : l'écran dit clairement que rien n'est actualisé")
        ok("BTP-777-ABC" in txt, "mode avion : la carte BTP s'affiche (déchiffrée sur le téléphone)")
        ok("pas une vérification officielle" in txt and "par votre employeur" in txt, "le dernier contrôle n'est pas présenté comme officiel")
        ok("Enregistré sur ce téléphone le" in txt and "il y a 1 j" in txt, "date et ancienneté de la copie affichées")
        ok("Résidence Test" in txt and "Portail gris rue arrière" in txt and "48.86" in txt, "accès du chantier et GPS disponibles hors ligne")
        ok("codes d’accès ne sont jamais copiés" in txt.replace("’", "’"), "rappel : codes d'accès jamais sur le téléphone")
        raw = await page.evaluate("""() => new Promise(res => { const r = indexedDB.open('wesha-offline', 1); r.onsuccess = () => {
            const q = r.result.transaction('kv').objectStore('kv').getAll(); q.onsuccess = () => res(JSON.stringify(q.result)); }; })""")
        ok("BTP-777-ABC" not in raw and "Portail gris" not in raw, "dans la mémoire du navigateur : rien en clair")
        exportable = await page.evaluate("""() => new Promise(res => { const r = indexedDB.open('wesha-offline', 1); r.onsuccess = () => {
            const q = r.result.transaction('keys').objectStore('keys').get('main'); q.onsuccess = () => res(q.result.extractable); }; })""")
        ok(exportable is False, "la clé de chiffrement n'est pas exportable")

        # ===== Redémarrage, toujours sans réseau =====
        await page.close(); page = await ctx.new_page()
        await page.goto(BASE + "/app/#/hors-ligne", wait_until="load"); await page.wait_for_timeout(1500)
        ok("BTP-777-ABC" in await page.inner_text("body"), "après redémarrage sans réseau : toujours disponible")

        # ===== Copie modifiée =====
        await page.evaluate("""() => new Promise(res => { const r = indexedDB.open('wesha-offline', 1); r.onsuccess = () => {
            const st = r.result.transaction('kv', 'readwrite').objectStore('kv'); const q = st.get('snap:btp');
            q.onsuccess = () => { const v = q.result; v.ct[5] ^= 255; st.put(v, 'snap:btp').onsuccess = res; }; }; })""")
        await page.reload(wait_until="load"); await page.wait_for_timeout(1500)
        t2 = await page.inner_text("body")
        ok("BTP-777-ABC" not in t2 and "Aucune carte BTP enregistrée" in t2, "copie modifiée : refusée, jamais affichée")

        # ===== Autre compte sur le même téléphone =====
        other = dict(session); other["user"] = dict(session["user"], id="b9000000-0000-4000-8000-000000000009")
        await page.evaluate("s => localStorage.setItem('wesha-auth', JSON.stringify(s))", other)
        await page.reload(wait_until="load"); await page.wait_for_timeout(1500)
        ok("Résidence Test" not in await page.inner_text("body"), "un autre compte sur le même téléphone ne voit pas la copie")
        await b.close()
    fails = [m for c, m in results if not c]
    print(f">>> {len(results)-len(fails)}/{len(results)} contrôles en mode avion réussis")
    sys.exit(1 if fails else 0)

asyncio.run(main())
