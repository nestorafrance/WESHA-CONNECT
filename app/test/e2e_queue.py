# Test navigateur réel (Chrome) de la file hors ligne des relevés (§137) :
# mode avion, enregistrement, fermeture / réouverture, chiffrement local.
import asyncio, sys
from playwright.async_api import async_playwright

URL = "http://localhost:5179/test/harness/queue.html"
UID = "a1400000-0000-4000-8000-000000000002"
PAYLOAD = {"access": "acc-1", "org": "org-1", "site": "site-1", "intervention": "int-1", "category": "brut",
           "method": "cotes", "vals": {"A_HAUT": 120, "DECAISSE": -3}, "position": "saillie", "note": "TEXTE-SECRET"}

RAW_DUMP = """async () => {
  const db = await new Promise((r) => { const q = indexedDB.open('wesha-queue', 1); q.onsuccess = () => r(q.result); });
  const all = await new Promise((r) => { const q = db.transaction('ops').objectStore('ops').getAll(); q.onsuccess = () => r(q.result); });
  const blobs = await new Promise((r) => { const q = db.transaction('blobs').objectStore('blobs').getAll(); q.onsuccess = () => r(q.result); });
  const txt = (b) => new TextDecoder('latin1').decode(new Uint8Array(b));
  return { n: all.length, plain: all.map((s) => txt(s.ct)).join('|'), blobs: blobs.length, blobPlain: blobs.map((s) => txt(s.ct)).join('|') };
}"""

async def main():
    res = []
    def ok(c, m): res.append(bool(c)); print(("OK  " if c else "ÉCHEC ") + m)
    async with async_playwright() as p:
        b = await p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        ctx = await b.new_context()
        page = await ctx.new_page()
        await page.goto(URL); await page.wait_for_function("window.QREADY")
        await ctx.set_offline(True)
        ok(await page.evaluate("navigator.onLine") is False, "mode avion actif")
        it = await page.evaluate("([u, p]) => window.Q.enqueueSurvey(u, p)", [UID, PAYLOAD])
        ok(it["status"] == "local", "relevé enregistré « sur le téléphone » sans réseau")
        photo = await page.evaluate("""([u, p]) => window.Q.enqueueSurvey(u, {...p, method: 'photo', vals: {}},
            new Blob([new TextEncoder().encode('IMAGE-SECRETE')], {type: 'image/jpeg'}))""", [UID, PAYLOAD])
        ok(photo["payload"]["blobPath"] == f"org-1/site-1/acc-1/{photo['opId']}.jpg", "chemin de photo fixé dès l'enregistrement (reprise sans doublon)")
        # fermeture de l'application, puis réouverture (toujours sans réseau)
        await page.close()
        page = await ctx.new_page()
        await ctx.set_offline(False); await page.goto(URL); await page.wait_for_function("window.QREADY"); await ctx.set_offline(True)
        items = await page.evaluate("() => window.Q.listQueue()")
        ok(len(items) == 2, "après fermeture / réouverture : les 2 relevés sont toujours là")
        ok(all(i["status"] == "local" for i in items), "toujours « pas encore envoyé » (jamais déclaré transmis)")
        ok(items[0]["payload"]["vals"] == {"A_HAUT": 120, "DECAISSE": -3}, "cotes brutes intactes, signe conservé")
        raw = await page.evaluate(RAW_DUMP)
        ok(raw["n"] == 2 and "A_HAUT" not in raw["plain"] and "TEXTE-SECRET" not in raw["plain"], "stockage local chiffré (cotes illisibles en clair)")
        ok(raw["blobs"] == 1 and "IMAGE-SECRETE" not in raw["blobPlain"], "photo chiffrée sur l'appareil")
        # Un autre navigateur (autre clé) ne lit rien
        ctx2 = await b.new_context(); p2 = await ctx2.new_page()
        await p2.goto(URL); await p2.wait_for_function("window.QREADY")
        ok(len(await p2.evaluate("() => window.Q.listQueue()")) == 0, "un autre profil / appareil ne voit pas ces relevés")
        await b.close()
    print(f"{sum(res)}/{len(res)} contrôles réussis")
    sys.exit(0 if all(res) else 1)

asyncio.run(main())
