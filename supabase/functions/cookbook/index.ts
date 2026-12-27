import { createClient } from '@supabase/supabase-js';
import { createHandler } from '../_shared/api.ts';

const url = Deno.env.get('SUPABASE_URL'), key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
if (!url || !key) throw new Error('Supabase runtime credentials are missing.');
const admin = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
const origins = (Deno.env.get('ALLOWED_ORIGINS') ?? '').split(',').map(s => s.trim()).filter(Boolean);
// Optional: YOUTUBE_API_KEY enables YouTube recommendation searches;
// RECOMMENDATIONS_CRON_SECRET lets a daily schedule refresh recommendations.
// USDA_API_KEY raises food search from a trial limit to 1,000 lookups an hour;
// FOOD_DATA_CONTACT is sent to Open Food Facts, which asks apps for a contact.
// ANTHROPIC_API_KEY lets people describe food in their own words; it is billed by use.
Deno.serve(createHandler(admin, origins, key, { youtubeKey: Deno.env.get('YOUTUBE_API_KEY') ?? undefined, cronSecret: Deno.env.get('RECOMMENDATIONS_CRON_SECRET') ?? undefined, usdaKey: Deno.env.get('USDA_API_KEY') ?? undefined, claudeKey: Deno.env.get('ANTHROPIC_API_KEY') ?? undefined, foodContact: Deno.env.get('FOOD_DATA_CONTACT') ?? undefined }));
