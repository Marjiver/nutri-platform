# Emails d'authentification — réglages à faire dans Supabase

Ces trois réglages ne sont pas dans le dépôt : ils se font dans la console
Supabase du projet `phgjpwaptrrjonoimmne`. Sans eux, le code corrigé côté
site ne suffit pas.

Deux problèmes constatés le 5 septembre 2026, en essayant de réinitialiser le
mot de passe de Grégoire Martin :

- l'expéditeur du courriel s'appelait **« Supabase Auth »** et le contenu
  était en anglais ;
- le lien « Reset Password » menait à une **erreur 404**.

---

## 1. Autoriser les adresses de retour (le plus important)

`Authentication → URL Configuration`

Supabase n'accepte de renvoyer l'utilisateur que vers des adresses
déclarées. Si l'adresse demandée par le site n'y figure pas, elle est
ignorée et remplacée par la *Site URL* — c'est l'une des causes de la 404.

**Site URL**

```
https://nutridoc.calidoc-sante.fr
```

**Redirect URLs** (une par ligne, les deux hébergements)

```
https://nutridoc.calidoc-sante.fr/*
https://marjiver.github.io/nutri-platform/*
http://localhost:8777/*
```

Le site fabrique désormais ses adresses de retour avec `urlSite()`
(`js/core/auth.js`), qui repart du répertoire réel de la page : la racine sur
le domaine OVH, `/nutri-platform/` sur GitHub Pages. Auparavant il utilisait
`window.location.origin`, qui s'arrête au domaine — d'où un lien vers
`marjiver.github.io/login.html`, qui n'existe pas.

## 2. Envoyer les courriels depuis NutriDoc, pas depuis Supabase

`Authentication → Emails → SMTP Settings` → activer *Enable Custom SMTP*

Le compte Resend existe déjà (voir `SETUP-RESEND.md`), on réutilise la même
clé API.

| Champ | Valeur |
|---|---|
| Host | `smtp.resend.com` |
| Port | `465` |
| Username | `resend` |
| Password | la clé API Resend (`re_…`) |
| Sender email | `noreply@calidocsante.fr` |
| Sender name | `NutriDoc` |

C'est ce réglage qui remplace « Supabase Auth » par « NutriDoc » dans la
boîte de réception. Le domaine doit être vérifié dans Resend (SPF, DKIM,
DMARC) — sinon les courriels partent en indésirables.

## 3. Traduire les modèles de courriel

`Authentication → Emails → Templates`

### Reset Password

Sujet :

```
Réinitialiser votre mot de passe NutriDoc
```

Corps :

```html
<div style="font-family:'Outfit',Arial,sans-serif;max-width:520px;margin:0 auto;padding:32px 24px;color:#0d2018;">
  <div style="font-size:22px;font-weight:700;">Nutri<span style="color:#1D9E75;font-style:italic;">Doc</span></div>
  <div style="font-size:11px;color:#6b7b74;text-transform:uppercase;letter-spacing:.08em;margin-bottom:28px;">CaliDoc Santé</div>

  <h1 style="font-size:20px;font-weight:600;margin:0 0 12px;">Réinitialiser votre mot de passe</h1>
  <p style="font-size:15px;line-height:1.6;color:#4b5563;margin:0 0 24px;">
    Vous avez demandé un nouveau mot de passe pour votre compte NutriDoc.
    Ce lien est valable une heure et ne fonctionne qu'une fois.
  </p>

  <p style="margin:0 0 28px;">
    <a href="{{ .ConfirmationURL }}"
       style="display:inline-block;background:#12795a;color:#fff;text-decoration:none;padding:14px 28px;border-radius:999px;font-size:15px;font-weight:600;">
      Choisir un nouveau mot de passe
    </a>
  </p>

  <p style="font-size:13px;line-height:1.6;color:#6b7b74;margin:0 0 8px;">
    Si le bouton ne fonctionne pas, copiez cette adresse dans votre navigateur :
  </p>
  <p style="font-size:12px;color:#6b7b74;word-break:break-all;margin:0 0 28px;">{{ .ConfirmationURL }}</p>

  <p style="font-size:13px;line-height:1.6;color:#6b7b74;border-top:1px solid #eef4ee;padding-top:18px;margin:0;">
    Vous n'êtes pas à l'origine de cette demande ? Ignorez ce message, votre mot
    de passe reste inchangé.
  </p>
</div>
```

### Confirm signup

Sujet :

```
Confirmez votre inscription NutriDoc
```

Corps : reprendre le modèle ci-dessus en remplaçant le titre par
« Confirmez votre adresse », le texte par « Il ne reste qu'une étape pour
activer votre espace NutriDoc. » et le bouton par « Activer mon compte ».

---

## Vérifier que tout fonctionne

1. Page de connexion → « Mot de passe oublié ? » → saisir l'adresse.
2. Le courriel doit venir de **NutriDoc**, en français.
3. Le lien doit ouvrir **`nouveau-mot-de-passe.html`** (page créée pour cela)
   et non `login.html` : le formulaire de définition du mot de passe s'y
   trouve.
4. Après enregistrement, l'utilisateur est redirigé vers son espace selon son
   rôle.

Si la page affiche « Lien expiré ou déjà utilisé » alors que le courriel vient
d'arriver, c'est que l'adresse de retour n'est pas dans la liste du point 1.
