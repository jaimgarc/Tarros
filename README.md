# Tarros de notas - setup guide

A two-person Android web app (PWA) with two jars (**Día** and **Tarde/Noche**).
Notes are encrypted on the phone. Free hosting on GitHub Pages, free database on Supabase.

Files in this folder:

| File | What it is |
|---|---|
| `index.html` | The whole app (Spanish) |
| `config.js` | **You edit this**: your Supabase URL and public key |
| `crypto.js` | Encryption code |
| `schema.sql` | Full database setup (tables, privacy rules, draw logic, jar totals). Run **once** on a new, empty Supabase project |
| `update_draw_decision.sql` | Small update for the accept / put-back step after a draw. Needed if your database was set up **before** that feature existed. Not needed for a fresh setup |
| `update_jar_counts.sql` | Small update that adds the jar totals to a database that was set up **before** that feature existed. Not needed for a fresh setup |
| `manifest.json`, `sw.js`, `icon-*.png` | Make it installable on the home screen |

---

## Step 1 - Supabase (database and login)

1. Go to https://supabase.com, sign up, click **New project**. Pick a name, the region closest to you, and a database password (save it somewhere safe). Wait until the project is ready.
2. Open **SQL Editor > New query**, paste the full contents of `schema.sql`, click **Run**. You should see "Success. No rows returned". Run it only once; running it again on the same project fails with "already exists" errors.
3. **Close the doors to strangers:** Authentication > **Sign In / Providers** (older dashboards: Authentication > Settings) > turn **OFF** "Allow new users to sign up".
4. **Create the two logins:** Authentication > **Users** > **Add user** > **Create new user**.
   - Email `mariola@jarras.app`, choose a password, tick **Auto Confirm User**, Create.
   - Email `jaime@jarras.app`, choose a password, tick **Auto Confirm User**, Create.
   - **Use exactly these addresses.** The app builds the login from the name typed, so "Mariola" becomes `mariola@jarras.app`. Real email addresses will not work. (No email is ever sent. In the app you log in with just the name, "Mariola" or "Jaime".)
5. Go to **Project Settings > API** (or Data API) and copy the **Project URL** and the **anon / public** key.
6. Open `config.js` and paste both values in place of the `PASTE_...` texts. Never put the `service_role` key anywhere.

## Step 2 - GitHub Pages (hosting)

1. Sign up at https://github.com. Click **+ > New repository**, name it e.g. `tarros`, set it to **Public** (needed for free Pages; the files contain no secrets), click **Create repository**.
2. Click **uploading an existing file**, drag in **all files from this folder** (except `README.md` and `schema.sql`, which are optional), and click **Commit changes**.
3. Go to **Settings > Pages**. Under "Build and deployment", choose **Deploy from a branch**, branch `main`, folder `/ (root)`, **Save**.
4. After 1-2 minutes the page shows your address: `https://YOUR-USER.github.io/tarros/`.

To change anything later, edit the file on GitHub (or upload it again) and wait about a minute.

## Step 3 - Install on the two phones

1. Open the address in **Chrome** on each phone.
2. Menu (three dots) > **Install app** (or **Add to Home screen**). An icon appears like any other app.
3. Log in. **First time only:** Mariola (or Jaime) creates the **shared secret phrase** (at least 8 characters). The other person enters the same phrase on their phone. It is asked only once per phone.

## How it behaves

- Each person only sees their own notes. A note can be in one jar or in both.
- **Sacar de «jar»** sends a request to the other person. If they approve, one note is picked at random from that jar (from both people's notes, equal chances) and **both** see it. Nothing is deleted yet.
- Then the first person to answer decides: **Aceptar** deletes the note from that jar only (a note that is also in the other jar stays there). **Devolver al tarro** leaves the note exactly where it was, and it is never deleted.
- If they decline the request (or you cancel it), nothing happens either.
- Both people see the result and each presses **Cerrar**. No history is kept.
- Only one draw can be open at a time.
- Each jar tab shows the **total** notes in that jar from both people (for example "3 en total · 1 tuya"), and how many of them are yours. Only the numbers are shared, never the notes.

## Privacy: what the owner can and cannot see

- Note **text** is encrypted on the phone with a key made from the shared phrase. The database, the Supabase dashboard and you (as owner) only see scrambled text.
- You can still see **metadata**: who wrote a note, which jar, and when.
- **If the shared phrase is lost, the notes cannot be recovered.** There is no reset.
- To start over with a new phrase (this deletes all notes), run in the SQL Editor:
  `delete from keycheck; delete from notes;` and then on each phone log out (menu > Salir) and clear the site data in Chrome.

## Updating the app later

- **App changes** (`index.html`, etc.): upload the changed file to GitHub, wait about a minute, then reload the app (Ctrl+F5 on a computer; close and reopen the installed app on a phone).
- **Database changes:** when a change needs one, you get a small SQL file. Paste it into SQL Editor and Run it **once**. Do not re-run `schema.sql` on an existing project.
- **If you set up before the accept / put-back step:** run `update_draw_decision.sql` once, **before** uploading the new `index.html`. (Run `update_jar_counts.sql` too if you never ran it.)
- **If you set up before the jar totals feature:** run `update_jar_counts.sql` once. Until you do, the tabs show only your own counts.

## Good to know

- **Free-tier pause:** Supabase pauses a free project after about 7 days without activity. If the app stops loading, open the Supabase dashboard and click **Restore project**. Nothing is lost.
- The app needs an internet connection (it is designed that way so both phones share data).
- If the phrase on one phone does not match, notes show "No se puede descifrar". Log out and enter the right phrase.
- If you ever get an error creating a user with the `@jarras.app` address, use another address and change `EMAIL_DOMAIN` in `config.js` to match.
