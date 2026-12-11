// POST { petName, form, stage, hat, bg, ageMin, generation, lexicon, achievements, coins, mood, hunger, sick,
//        asleep, daycare, listed, petId } -> { ok: true }
// Publishes the caller's pet for friends and the leaderboard (tamagotchi_profiles, no client write access).
// Confirmed accounts only. The username comes from the account (app_metadata.username), the pet name goes through
// the shared nickname filter. { listed: false } hides the profile (friends cannot find or visit it any more).
// petId (UUID of the current pet, column pet_id of the marriage migration) ties marriage proposals to one pet;
// missing or malformed → null (that pet cannot marry until a current client publishes it). A pet id already used
// by another account's profile → 409 pet_taken (unique index), so nobody can pose as someone else's pet.
import { checkNickname } from '../_shared/profanity.ts';
import { HttpError, serve } from '../_server/http.ts';

const STAGES = ['egg', 'baby', 'child', 'teen', 'adult', 'senior', 'gone'];
const ID = /^[a-z]{2,16}$/;
const USERNAME = /^[a-z0-9_]{3,20}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function int(v: unknown, lo: number, hi: number): number {
  if (typeof v !== 'number' || !Number.isFinite(v)) throw new HttpError(400, 'invalid');
  return Math.min(hi, Math.max(lo, Math.round(v)));
}
const bool = (v: unknown) => v === true;
function id(v: unknown, nullable: boolean): string | null {
  if (v === null && nullable) return null;
  if (typeof v !== 'string' || !ID.test(v)) throw new HttpError(400, 'invalid');
  return v;
}

serve(async ({ userId, user, body, db }) => {
  const meta = (user.app_metadata ?? {}) as { username?: unknown; email_verified?: unknown };
  if (user.is_anonymous || meta.email_verified !== true) {
    throw new HttpError(403, 'not_active', 'Online-Funktionen gibt es nur für bestätigte Konten.');
  }
  const username = typeof meta.username === 'string' && USERNAME.test(meta.username) ? meta.username : null;
  if (!username) throw new HttpError(403, 'no_username', 'Bitte lege zuerst einen Benutzernamen fest.');

  if (body.listed === false) {
    const { error } = await db.from('tamagotchi_profiles').update({ listed: false }).eq('user_id', userId);
    if (error) throw error;
    return { ok: true };
  }

  const name = checkNickname(body.petName as string);
  if (!name.ok) {
    throw new HttpError(
      400,
      name.reason,
      name.reason === 'profane' ? 'Dieser Name ist nicht erlaubt.' : 'Der Name braucht 3 bis 16 Zeichen.',
    );
  }
  const stage = body.stage;
  if (typeof stage !== 'string' || !STAGES.includes(stage)) throw new HttpError(400, 'invalid');

  const row = {
    user_id: userId,
    username,
    pet_name: name.nickname,
    form: id(body.form, false),
    stage,
    hat: id(body.hat ?? null, true),
    bg: id(body.bg ?? null, true),
    age_min: int(body.ageMin, 0, 100_000_000),
    generation: int(body.generation, 1, 1_000_000),
    lexicon: int(body.lexicon, 0, 100),
    achievements: int(body.achievements, 0, 100),
    coins: int(body.coins, 0, 100_000_000),
    mood: int(body.mood, 0, 4),
    hunger: int(body.hunger, 0, 4),
    sick: bool(body.sick),
    asleep: bool(body.asleep),
    daycare: bool(body.daycare),
    pet_id: typeof body.petId === 'string' && UUID.test(body.petId) ? body.petId.toLowerCase() : null,
    listed: true,
    updated_at: new Date().toISOString(),
  };
  const { error } = await db.from('tamagotchi_profiles').upsert(row);
  if (error) {
    // unique pet_id: this pet is already published by another account (e.g. an imported backup)
    if (error.code === '23505' && row.pet_id && /tamagotchi_profiles_pet\b|\(pet_id\)/.test(`${error.message} ${error.details ?? ''}`)) {
      throw new HttpError(409, 'pet_taken', 'Dieses Haustier ist schon in einem anderen Konto veröffentlicht.');
    }
    throw error;
  }
  return { ok: true };
});
