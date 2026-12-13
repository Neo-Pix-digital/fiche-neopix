// NéoPix · fiche découverte · accès aux documents déposés (bucket privé « fiche-docs »)
//
// Le bucket n'a plus d'adresse publique. Cette fonction serveur est le seul accès aux fichiers :
//  - « lien »            : lien signé valable 10 minutes pour un document ENREGISTRÉ dans la fiche ;
//  - « retirer »         : retire un document de la fiche ET efface le fichier stocké ;
//  - « supprimer_fiche » : supprime une fiche et tous ses fichiers (clé d'administration de la fiche exigée).
// Qui détient le lien de la fiche (son identifiant, impossible à deviner) accède à ses documents :
// c'est le même droit que pour remplir la fiche. Aucune liste de fichiers n'est jamais renvoyée.
import { createClient } from "npm:@supabase/supabase-js@2";

const ORIGINES = ["https://neo-pix-digital.github.io"];
const BUCKET = "fiche-docs";
const DUREE_LIEN = 600; // secondes
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

function entetes(req: Request): HeadersInit {
  const origine = req.headers.get("origin") ?? "";
  return {
    "Access-Control-Allow-Origin": ORIGINES.includes(origine) ? origine : ORIGINES[0],
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
    "Cache-Control": "no-store",
    "Content-Type": "application/json; charset=utf-8",
  };
}

function reponse(req: Request, corps: unknown, statut = 200): Response {
  return new Response(JSON.stringify(corps), { status: statut, headers: entetes(req) });
}

// Le document doit être enregistré dans la fiche (chemin « <identifiant de fiche>/<fichier> »)
async function documentDeLaFiche(fiche: string, chemin: string): Promise<boolean | null> {
  const { data, error } = await sb.from("fiches").select("files").eq("id", fiche).maybeSingle();
  if (error) throw error;
  if (!data) return null;
  return Array.isArray(data.files) && data.files.some((f: { path?: string }) => f && f.path === chemin);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: entetes(req) });
  if (req.method !== "POST") return reponse(req, { erreur: "Méthode non autorisée" }, 405);

  let corps: Record<string, unknown>;
  try {
    corps = await req.json();
  } catch {
    return reponse(req, { erreur: "Requête illisible" }, 400);
  }
  const action = corps?.action;
  const fiche = typeof corps?.fiche === "string" ? corps.fiche : "";
  if (!UUID.test(fiche)) return reponse(req, { erreur: "Fiche invalide" }, 400);

  try {
    if (action === "lien" || action === "retirer") {
      const chemin = typeof corps.chemin === "string" ? corps.chemin : "";
      if (!chemin.startsWith(fiche + "/") || chemin.length > 400 || chemin.includes("..")) {
        return reponse(req, { erreur: "Document invalide" }, 400);
      }
      const present = await documentDeLaFiche(fiche, chemin);
      if (!present) return reponse(req, { erreur: "Document introuvable" }, 404);

      if (action === "lien") {
        const { data, error } = await sb.storage.from(BUCKET).createSignedUrl(chemin, DUREE_LIEN);
        if (error || !data?.signedUrl) return reponse(req, { erreur: "Document indisponible" }, 404);
        return reponse(req, { url: data.signedUrl, expire_dans: DUREE_LIEN });
      }

      // Retrait : le fichier stocké d'abord, puis la référence dans la fiche
      const { error: e1 } = await sb.storage.from(BUCKET).remove([chemin]);
      if (e1) throw e1;
      const { error: e2 } = await sb.rpc("remove_file", { p_id: fiche, p_path: chemin });
      if (e2) throw e2;
      return reponse(req, { ok: true });
    }

    if (action === "supprimer_fiche") {
      const cle = typeof corps.cle === "string" ? corps.cle : null;
      const { data: admin, error } = await sb.rpc("fiche_is_admin", { p_key: cle });
      if (error) throw error;
      if (!admin) return reponse(req, { erreur: "Clé incorrecte" }, 403);

      // Tous les fichiers du dossier de la fiche, par lots
      for (let tour = 0; tour < 50; tour++) {
        const { data: liste, error: el } = await sb.storage.from(BUCKET).list(fiche, { limit: 100 });
        if (el) throw el;
        if (!liste || liste.length === 0) break;
        const { error: er } = await sb.storage.from(BUCKET).remove(liste.map((o) => `${fiche}/${o.name}`));
        if (er) throw er;
      }
      const { error: ed } = await sb.rpc("admin_delete", { p_key: cle, p_id: fiche });
      if (ed) throw ed;
      return reponse(req, { ok: true });
    }

    return reponse(req, { erreur: "Action inconnue" }, 400);
  } catch (e) {
    console.error("fiche-documents", e);
    return reponse(req, { erreur: "Erreur du serveur" }, 500);
  }
});
