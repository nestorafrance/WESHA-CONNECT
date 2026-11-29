# Parcours technicien du relevé, dans la VRAIE application construite et un vrai
# Chrome. Le serveur Supabase est SIMULÉ ici (ce bac à sable ne peut pas le
# joindre) : ce test vérifie l'écran, la saisie, la file hors ligne et l'appel
# envoyé ; les droits côté serveur sont vérifiés par supabase/tests/surveys.sql.
import asyncio, json, sys, time, uuid
from playwright.async_api import async_playwright

BASE = "http://localhost:4173/app/"
UID, ORG, SITE, INT = "a1400000-0000-4000-8000-000000000002", "0a140000-0000-4000-8000-00000000000a", "5e000000-0000-4000-8000-000000000001", "1e000000-0000-4000-8000-000000000001"
DATA = {
  "profiles": {"id": UID, "first_name": "Karim", "last_name": "Test", "phone": None, "avail_from": "07:00", "avail_to": "17:00"},
  "memberships": [{"id": "m1", "organization_id": ORG, "role": "technician", "job_title": None,
                   "organizations": {"id": ORG, "legal_name": "H-Creation (simulé)", "siren": "714111111", "naf_code": None, "verification": "verified", "is_demo": True}}],
  "interventions": {"id": INT, "title": "Relevé ASC1", "organization_id": ORG, "site_id": SITE},
  "sites": {"name": "Résidence Les Tilleuls"},
  "survey_structures": [{"id": "st1", "label": "ASC1"}],
  "survey_levels": [{"id": "lv1", "structure_id": "st1", "label": "RDC", "sort_order": 1}, {"id": "lv2", "structure_id": "st1", "label": "R+1", "sort_order": 2}],
  "survey_accesses": [{"id": "ac1", "level_id": "lv1", "structure_id": "st1", "face": "A", "access_type": "public", "added_on_site": False},
                      {"id": "ac2", "level_id": "lv2", "structure_id": "st1", "face": "A", "access_type": "public", "added_on_site": False}],
}
calls = []

async def handle(route, request):
    url = request.url
    if "/rest/v1/rpc/" in url:
        name = url.split("/rpc/")[1].split("?")[0]
        body = json.loads(request.post_data or "{}")
        calls.append((name, body))
        if name == "record_survey":
            return await route.fulfill(status=200, content_type="application/json", body=json.dumps(str(uuid.uuid5(uuid.NAMESPACE_URL, body["p_client_op"]))))
        return await route.fulfill(status=200, content_type="application/json", body="null")
    if "/rest/v1/" in url:
        table = url.split("/rest/v1/")[1].split("?")[0]
        val = DATA.get(table, [])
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
        await page.goto(BASE + f"#/releve/{INT}")
        await page.reload()
        try:
            await page.wait_for_selector("table.sheet", timeout=8000)
        except Exception:
            print(await page.inner_text("body")); await page.screenshot(path="/tmp/dbg.png"); raise
        ok(await page.locator("text=Résidence Les Tilleuls").count() > 0, "contexte prérempli : chantier affiché")
        # ----- Fiche en tableau (une ligne par porte) -----
        ok(await page.locator("table.sheet tbody tr").count() == 2, "tableau : une ligne par porte (RDC, R+1)")
        heads = await page.locator("table.sheet thead th").all_inner_texts()
        ok(heads[:5] == ["Niveau", "A haut", "A bas", "B haut", "B bas"], "colonnes dans l'ordre de la fiche : A haut, A bas, B haut, B bas…")
        ok(await page.locator("text=Paramètres internes").count() == 0, "aucun paramètre interne pour le technicien")
        await page.fill("input[aria-label='RDC A haut']", "120")
        await page.fill("input[aria-label='RDC DECAISSE'], input[aria-label='RDC Décaissé']", "-2,5")
        await page.fill("input[aria-label='R+1 A haut']", "12a")
        ok(await page.input_value("input[aria-label='R+1 A haut']") == "", "lettres refusées dans une case")
        await page.fill("input[aria-label='R+1 B haut']", "95,5")
        await page.select_option("select[aria-label='RDC position']", "saillie")
        await page.screenshot(path="/tmp/releve-0-tableau.png", full_page=True)
        await page.reload(); await page.wait_for_selector("table.sheet")
        ok(await page.input_value("input[aria-label='RDC A haut']") == "120", "brouillon conservé après fermeture / réouverture")
        await page.click("button:has-text('Enregistrer la fiche')")
        for _ in range(40):
            if len([c for c in calls if c[0] == "record_survey"]) >= 2: break
            await page.wait_for_timeout(250)
        sent = sorted([c[1] for c in calls if c[0] == "record_survey"], key=lambda b: b["p_access"])
        ok(len(sent) == 2 and sent[0]["p_access"] == "ac1" and sent[0]["p_vals"] == {"A_HAUT": 120, "DECAISSE": -2.5} and sent[0]["p_position"] == "saillie"
           and sent[1]["p_access"] == "ac2" and sent[1]["p_vals"] == {"B_HAUT": 95.5}, "une ligne = un relevé par porte, seulement les cases remplies")
        ok(await page.input_value("input[aria-label='RDC A haut']") == "", "après enregistrement, la fiche est vidée (valeurs affichées en gris)")
        calls.clear()
        await page.click("summary:has-text('Ajouter un niveau')")
        await page.screenshot(path="/tmp/releve-1-portes.png", full_page=True)
        ok(await page.locator("button.door").first.inner_text() and "R+1" in (await page.locator("button.door").first.inner_text()), "vue verticale : le niveau le plus haut en premier")
        ok("À relever" in (await page.locator("button.door").first.inner_text()), "état de la porte affiché en texte (pas seulement en couleur)")
        await page.click("button.door:has-text('RDC')")
        for label in ["Photographier mon dessin", "Insérer mes cotes", "Dessiner librement"]:
            ok(await page.locator(f"button.big-action:has-text('{label}')").count() == 1, f"grande action « {label} »")
        ok(await page.locator("text=ASC1 · RDC · face A").count() > 0, "porte choisie affichée en gros")
        ok(await page.locator("text=Paramètres internes").count() == 0 and await page.locator("text=Profirst").count() == 0, "aucun paramètre interne ni Profirst pour le technicien")
        await page.screenshot(path="/tmp/releve-2-actions.png", full_page=True)
        await page.click("text=Insérer mes cotes")
        for k in ["1", "2", "0"]: await page.click(f".keypad button:text-is('{k}')")
        await page.click(".keypad button.ok")
        ok(await page.locator(".cote.on span:text-is('A bas')").count() == 1, "après OK, la cote suivante (A bas) est proposée")
        for k in ["±", "3"]: await page.click(f".keypad button:text-is('{k}')")
        await page.click(".cote:has-text('Décaissé')")
        for k in ["±", "2", ",", "5"]: await page.click(f".keypad button:text-is('{k}')")
        await page.click(".keypad button.ok")
        await page.click("svg.plan-schema g[aria-label^='PL :']")
        ok(await page.locator(".cote.on span:text-is('Passage libre — largeur')").count() == 1, "schéma de dessus : toucher PL ouvre la largeur du passage libre")
        await page.click("svg.plan-schema g[aria-label^='Passage libre hauteur']")
        ok(await page.locator(".cote.on span:text-is('Passage libre — hauteur')").count() == 1, "schéma de face : toucher PL ouvre la hauteur")
        await page.click("svg.plan-schema g[aria-label^='A :']")
        ok(await page.locator(".cote.on span:text-is('A haut')").count() == 1, "schéma de dessus : toucher A ouvre A haut")
        await page.click("button.choice:has-text('En saillie')")
        await page.screenshot(path="/tmp/releve-3-cotes.png", full_page=True)
        await page.click("button:has-text('Enregistrer')")
        await page.wait_for_selector("text=Envoyé au bureau", timeout=10000)
        sent = [c for c in calls if c[0] == "record_survey"]
        ok(len(sent) == 1 and sent[0][1]["p_vals"] == {"A_HAUT": 120, "DECAISSE": -2.5}, "envoyé : A haut 120 et décaissé −2,5 (la saisie « −3 » non validée par OK n'est pas envoyée)")
        ok(sent[0][1]["p_position"] == "saillie" and sent[0][1]["p_int"] == INT and sent[0][1]["p_category"] == "brut", "position et intervention jointes, catégorie « brut »")
        # Mode avion
        await ctx.set_offline(True)
        await page.click("text=Insérer mes cotes")
        for k in ["9", "5"]: await page.click(f".keypad button:text-is('{k}')")
        await page.click(".keypad button.ok")
        await page.click("button:has-text('Enregistrer')")
        await page.wait_for_selector("text=Sur le téléphone — pas encore envoyé")
        ok(len([c for c in calls if c[0] == "record_survey"]) == 1, "mode avion : rien n'est envoyé, affiché « sur le téléphone »")
        await page.screenshot(path="/tmp/releve-4-hors-ligne.png", full_page=True)
        await ctx.set_offline(False)
        await page.evaluate("window.dispatchEvent(new Event('online'))")
        for _ in range(40):
            if len([c for c in calls if c[0] == "record_survey"]) == 2: break
            await page.wait_for_timeout(250)
        sent = [c for c in calls if c[0] == "record_survey"]
        ok(len(sent) == 2 and sent[1][1]["p_vals"] == {"A_HAUT": 95}, "retour du réseau : envoi automatique")
        ok(sent[0][1]["p_client_op"] != sent[1][1]["p_client_op"], "chaque relevé a son identifiant d'opération")
        await page.click("text=Porte suivante")
        ok(await page.locator("text=ASC1 · R+1 · face A").count() > 0, "« porte suivante » passe au niveau R+1")
        await page.click("text=Dessiner librement")
        box = await page.locator("canvas.sketch").bounding_box()
        await page.mouse.move(box["x"] + 40, box["y"] + 40); await page.mouse.down()
        await page.mouse.move(box["x"] + 200, box["y"] + 160, steps=8); await page.mouse.up()
        await page.click("button:has-text('Enregistrer')")
        for _ in range(40):
            if any(c[0] == "record_survey" and c[1]["p_method"] == "dessin" for c in calls): break
            await page.wait_for_timeout(250)
        d = [c for c in calls if c[0] == "record_survey" and c[1]["p_method"] == "dessin"]
        ok(len(d) == 1 and d[0][1]["p_photo"].startswith(f"{ORG}/{SITE}/ac2/") and d[0][1]["p_photo"].endswith(".png"), "dessin libre envoyé comme image, sans cote inventée")
        # ----- Bureau (dirigeant) : conflit signalé, préparation, export -----
        DATA["memberships"][0]["role"] = "owner"
        DATA["survey_entries"] = [
          {"id": "e1", "access_id": "ac1", "category": "brut", "version": 1, "vals": {"A_HAUT": 120, "A_BAS": 118, "PL_HAUT": 2100}, "position": "saillie",
           "method": "cotes", "photo_path": None, "author": "u-karim", "author_label": "Karim", "created_at": "2026-11-29T10:00:00Z"},
          {"id": "e2", "access_id": "ac1", "category": "brut", "version": 2, "vals": {"A_HAUT": 124}, "position": None,
           "method": "cotes", "photo_path": None, "author": "u-lucas", "author_label": "Lucas", "created_at": "2026-11-29T11:00:00Z"},
          {"id": "e3", "access_id": "ac1", "category": "client", "version": 1, "vals": {"G": 200}, "position": None,
           "method": "bureau", "photo_path": None, "author": "u-sophie", "author_label": "Sophie", "created_at": "2026-11-29T12:00:00Z"}]
        p2 = await ctx.new_page()
        await p2.goto(BASE + f"#/releve/{INT}"); await p2.reload()
        await p2.wait_for_selector("table.sheet")
        await p2.wait_for_timeout(800)
        ok(await p2.get_attribute("input[aria-label='RDC A haut']", "placeholder") == "124", "tableau : la dernière valeur envoyée s'affiche en gris dans la case")
        await p2.click("summary:has-text('Ajouter un niveau')")
        ok("Relevé" in await p2.locator("button.door:has-text('RDC')").inner_text(), "porte RDC : « ● Relevé » (état lu sur le serveur)")
        await p2.click("button.door:has-text('RDC')")
        await p2.click("text=Bureau : préparer, valider, exporter")
        await p2.wait_for_selector("text=Préparation")
        body = await p2.inner_text("body")
        ok("Deux mesures différentes pour A haut : 120 (Karim) / 124 (Lucas)" in body, "conflit Karim / Lucas signalé, les deux valeurs gardées")
        ok("2300" in body, "F proposé = 2100 + 200 = 2300 (à valider)")
        ok("Paramètres internes" in body and "Fichier Profirst" in body, "le bureau voit paramètres internes et Profirst")
        await p2.screenshot(path="/tmp/releve-5-bureau.png", full_page=True)
        async with p2.expect_download() as dl:
            await p2.click("text=Télécharger le tableau de cet ascenseur")
        path = await (await dl.value).path()
        lines = open(path, encoding="utf-8-sig").read().strip().split("\n")
        ok(len(lines) == 3 and lines[0].startswith("REF;ETAGE;A_HAUT") and lines[1].startswith("ASC1;RDC;;"), "tableau Profirst : en-tête + une ligne par porte (2), valeurs non validées laissées vides")
        await b.close()
    print(f"{sum(res)}/{len(res)} contrôles réussis")
    sys.exit(0 if all(res) else 1)

asyncio.run(main())
