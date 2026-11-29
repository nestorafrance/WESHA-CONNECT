# Accueils simplifiés (technicien, chef / chargé d'affaires) dans la vraie
# application construite, vrai Chrome, serveur Supabase SIMULÉ.
import asyncio, json, sys, time, datetime, subprocess
from playwright.async_api import async_playwright

BASE = "http://localhost:4173/app/"
UID, ORG, SITE, INT = "a1400000-0000-4000-8000-000000000002", "0a140000-0000-4000-8000-00000000000a", "5e000000-0000-4000-8000-000000000001", "1e000000-0000-4000-8000-000000000001"
TODAY = datetime.date.today().isoformat()
ROLE = {"v": "technician"}
def data():
    return {
      "profiles": {"id": UID, "first_name": "Karim", "last_name": "Benali", "phone": None, "avail_from": "07:00", "avail_to": "17:00"},
      "memberships": [{"id": "m1", "organization_id": ORG, "role": ROLE["v"], "job_title": None,
                       "organizations": {"id": ORG, "legal_name": "H-Creation (simulé)", "siren": "714111111", "naf_code": None, "verification": "verified", "is_demo": True}}],
      "site_participants": [{"kind": "entreprise"}],
      "interventions": [{"id": INT, "title": "Relevé ASC1", "site_id": SITE, "organization_id": ORG, "date_planned": TODAY, "date_confirmed": None,
                         "start_time": "08:00:00", "status": "planifie", "kind": "releve", "go_required": False, "go_status": "none", "go_decider_org_id": ORG,
                         "sites": {"name": "Résidence Les Tilleuls", "city": "Lyon"}}],
      "sites": [{"id": SITE, "name": "Résidence Les Tilleuls", "address": "12 rue des Tilleuls", "postal_code": "69003", "city": "Lyon", "latitude": 45.75, "longitude": 4.85,
                 "access_notes": "Entrée par la cour, badge au gardien", "parking_notes": "Parking visiteurs B2", "delivery_notes": None, "hours": "7h30 – 17h",
                 "amenities": None, "safety_notes": "Casque obligatoire", "contacts": "Gardien 06 00 00 00 00"}],
      "btp_cards": [{"card_number": "BTP123456", "expires_on": "2028-05-01", "status": "verifiee", "verified_at": TODAY, "verification_note": None}],
    }

async def handle(route, request):
    url = request.url
    if "/rest/v1/rpc/" in url:
        return await route.fulfill(status=200, content_type="application/json", body="[]")
    if "/rest/v1/" in url:
        table = url.split("/rest/v1/")[1].split("?")[0]
        val = data().get(table, [])
        single = "pgrst.object" in (request.headers.get("accept") or "")
        if single and isinstance(val, list): val = val[0] if val else None
        if not single and isinstance(val, dict): val = [val]
        return await route.fulfill(status=200, content_type="application/json", body=json.dumps(val))
    return await route.fulfill(status=200, content_type="application/json", body="{}")

async def main():
    res = []
    def ok(c, m): res.append(bool(c)); print(("OK  " if c else "ÉCHEC ") + m)
    async with async_playwright() as p:
        b = await p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        ctx = await b.new_context(viewport={"width": 390, "height": 844}, device_scale_factor=2, is_mobile=True, has_touch=True)
        await ctx.route("**/*.supabase.co/**", handle)
        page = await ctx.new_page()
        await page.goto(BASE)
        sess = {"access_token": "simule", "refresh_token": "simule", "token_type": "bearer", "expires_in": 3600,
                "expires_at": int(time.time()) + 3600, "user": {"id": UID, "email": "tech@hcreation.test", "aud": "authenticated", "role": "authenticated"}}
        await page.evaluate("s => localStorage.setItem('wesha-auth', JSON.stringify(s))", sess)
        await page.reload()
        await page.wait_for_selector(".id-card", timeout=10000)
        await page.wait_for_selector(".mission")
        body = await page.inner_text("main")
        ok("Karim Benali" in body and "H-Creation (simulé)" in body, "identité : nom et entreprise")
        ok("BTP123456" in body and "vérifiée" in body, "carte BTP : numéro et état en texte")
        ok("Aujourd’hui" in body and "Résidence Les Tilleuls" in body and "12 rue des Tilleuls" in body, "mission du jour : chantier et adresse")
        for l in ["Y aller", "Accès", "QR", "Relevé"]:
            ok(await page.locator(f".mission-actions >> text={l}").count() == 1, f"bouton « {l} »")
        ok(await page.locator(".tiles").count() == 0 and "14 prochains jours" not in body, "plus de tuiles ni de longues listes")
        ok(len(body.strip().splitlines()) < 40, f"écran court ({len(body.strip().splitlines())} lignes de texte)")
        await page.screenshot(path="/tmp/home-tech.png", full_page=True)
        await page.click(".mission-actions >> text=Accès")
        acc = await page.inner_text(".acces")
        ok("badge au gardien" in acc and "Casque obligatoire" in acc and "codes d’accès ne sont jamais affichés" in acc, "accès : consignes, sans code")
        await page.click(".mission-actions >> text=QR")
        await page.wait_for_selector("svg.qr")
        el = page.locator("svg.qr"); await el.screenshot(path="/tmp/qr.png")
        out = subprocess.run(["python3", "-c", "import cv2;d=cv2.QRCodeDetector();print(d.detectAndDecode(cv2.imread('/tmp/qr.png'))[0])"], capture_output=True, text=True).stdout.strip()
        ok(out.endswith(f"/app/#/chantier/{SITE}"), f"QR lisible par un lecteur : ouvre le chantier ({out[-50:]})")
        await page.screenshot(path="/tmp/home-tech-qr.png", full_page=True)
        await page.click(".mission-actions >> text=Relevé")
        ok(page.url.endswith(f"#/releve/{INT}"), "« Relevé » ouvre directement la fiche")
        # Hors ligne : la copie chiffrée prend le relais (préparée par le retour à l'accueil en ligne)
        # ----- Chargé d'affaires -----
        ROLE["v"] = "manager"
        p2 = await ctx.new_page(); await p2.goto(BASE); await p2.reload()
        await p2.wait_for_selector("text=À traiter", timeout=10000)
        body2 = await p2.inner_text("main")
        ok(await p2.locator(".tiles").count() == 0 and "14 prochains jours" not in body2, "chargé d'affaires : une seule liste « À traiter », plus de tuiles")
        ok("Rien à traiter" in body2, "rien en attente : une seule ligne")
        await p2.screenshot(path="/tmp/home-ca.png", full_page=True)
        await b.close()
    print(f"{sum(res)}/{len(res)} contrôles réussis")
    sys.exit(0 if all(res) else 1)

asyncio.run(main())
