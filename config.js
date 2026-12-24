// Fill these two values from: Supabase > Project Settings > API
// Both are public by design (security comes from the database rules).
window.APP_CONFIG = {
  SUPABASE_URL: "PASTE_YOUR_PROJECT_URL_HERE",       // e.g. https://abcdxyz.supabase.co
  SUPABASE_ANON_KEY: "PASTE_YOUR_ANON_PUBLIC_KEY_HERE",
  USERS: ["Mariola", "Jaime"],                        // login names (case-insensitive)
  EMAIL_DOMAIN: "jarras.app"                          // login "Jaime" -> jaime@jarras.app
};
