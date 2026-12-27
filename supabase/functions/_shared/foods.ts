import { DomainError, clean, unitInfo, type IngredientLine } from './domain.ts';

// Food lookups for the health log. USDA FoodData Central covers plain foods and
// many US packages (public domain, free key); Open Food Facts covers packages
// worldwide (filled in by volunteers). Lookups carry only the words or barcode
// being looked up, never who is asking, and nothing here is stored.

/** Every amount is per 100 g (or 100 ml) in the unit shown. An unknown amount is left out, never zero. */
const NUTRIENTS = {
    calories: 'kcal', protein: 'g', carbs: 'g', fat: 'g', fiber: 'g', sugar: 'g', saturatedFat: 'g', monounsaturatedFat: 'g', polyunsaturatedFat: 'g',
    cholesterol: 'mg', sodium: 'mg', potassium: 'mg', calcium: 'mg', iron: 'mg', magnesium: 'mg', phosphorus: 'mg', zinc: 'mg', copper: 'mg', manganese: 'mg', selenium: 'mcg',
    vitaminA: 'mcg', vitaminC: 'mg', vitaminD: 'mcg', vitaminE: 'mg', vitaminK: 'mcg', thiamin: 'mg', riboflavin: 'mg', niacin: 'mg', vitaminB6: 'mg', folate: 'mcg', vitaminB12: 'mcg', caffeine: 'mg',
} as const;
export type Nutrient = keyof typeof NUTRIENTS;
export type Amounts = Partial<Record<Nutrient, number>>;
export type Portion = { label: string; quantity: number };
export type Food = {
    id: string; name: string; brand: string; source: 'usda' | 'openfoodfacts';
    /** What `quantity` and the amounts are measured in. */
    basis: 'g' | 'ml';
    per100: Amounts; portions: Portion[];
};

const USDA_IDS: Record<number, Nutrient> = {
    1003: 'protein', 1005: 'carbs', 1004: 'fat', 1079: 'fiber', 2000: 'sugar', 1063: 'sugar', 1258: 'saturatedFat', 1292: 'monounsaturatedFat', 1293: 'polyunsaturatedFat',
    1253: 'cholesterol', 1093: 'sodium', 1092: 'potassium', 1087: 'calcium', 1089: 'iron', 1090: 'magnesium', 1091: 'phosphorus', 1095: 'zinc', 1098: 'copper', 1101: 'manganese', 1103: 'selenium',
    1106: 'vitaminA', 1162: 'vitaminC', 1114: 'vitaminD', 1109: 'vitaminE', 1185: 'vitaminK', 1165: 'thiamin', 1166: 'riboflavin', 1167: 'niacin', 1175: 'vitaminB6', 1177: 'folate', 1178: 'vitaminB12', 1057: 'caffeine',
};
// Kilocalories as measured, then the two calculated forms newer entries use.
const USDA_ENERGY = [1008, 2048, 2047];
const USDA_VITAMIN_D_IU = 1110, USDA_KILOJOULES = 1062;
const OFF_NAMES: Record<string, Nutrient> = {
    proteins: 'protein', carbohydrates: 'carbs', fat: 'fat', fiber: 'fiber', sugars: 'sugar', 'saturated-fat': 'saturatedFat', 'monounsaturated-fat': 'monounsaturatedFat', 'polyunsaturated-fat': 'polyunsaturatedFat',
    cholesterol: 'cholesterol', sodium: 'sodium', potassium: 'potassium', calcium: 'calcium', iron: 'iron', magnesium: 'magnesium', phosphorus: 'phosphorus', zinc: 'zinc', copper: 'copper', manganese: 'manganese', selenium: 'selenium',
    'vitamin-a': 'vitaminA', 'vitamin-c': 'vitaminC', 'vitamin-d': 'vitaminD', 'vitamin-e': 'vitaminE', 'vitamin-k': 'vitaminK', 'vitamin-b1': 'thiamin', 'vitamin-b2': 'riboflavin', 'vitamin-pp': 'niacin', 'vitamin-b6': 'vitaminB6', 'vitamin-b9': 'folate', 'vitamin-b12': 'vitaminB12', caffeine: 'caffeine',
};
const PER_GRAM: Record<string, number> = { g: 1, mg: 1000, mcg: 1000000 };
const amount = (value: unknown, max: number) => { const n = typeof value === 'string' && value.trim() ? Number(value) : value; return typeof n === 'number' && Number.isFinite(n) && n >= 0 && n <= max ? n : undefined; };
const tidy = (n: number) => Math.round(n * 1000) / 1000;

/** Moves an amount to the unit this app uses, or gives up on units it doesn't know. */
function inUnit(value: number, unit: string, nutrient: Nutrient) {
    const from = { ug: 'mcg', 'µg': 'mcg', mcg_rae: 'mcg', mg_ate: 'mg' }[unit.toLowerCase()] ?? unit.toLowerCase(), to = NUTRIENTS[nutrient];
    if (from === to) return value;
    return PER_GRAM[from] && PER_GRAM[to] ? value / PER_GRAM[from] * PER_GRAM[to] : undefined;
}
/** USDA answers name the same nutrient differently in search results and in full records. */
function usdaAmounts(rows: any): Amounts {
    const out: Amounts = {}, byId = new Map<number, { value: number; unit: string }>();
    for (const row of Array.isArray(rows) ? rows : []) {
        const id = Number(row?.nutrientId ?? row?.nutrient?.id), value = amount(row?.value ?? row?.amount, 1000000), unit = String(row?.unitName ?? row?.nutrient?.unitName ?? '');
        if (value !== undefined && !byId.has(id)) byId.set(id, { value, unit });
    }
    for (const id of USDA_ENERGY) if (out.calories === undefined && byId.has(id)) out.calories = byId.get(id)!.value;
    if (out.calories === undefined && byId.has(USDA_KILOJOULES)) out.calories = tidy(byId.get(USDA_KILOJOULES)!.value / 4.184);
    for (const [id, nutrient] of Object.entries(USDA_IDS)) {
        const found = byId.get(Number(id)); if (!found || out[nutrient] !== undefined) continue;
        const value = inUnit(found.value, found.unit, nutrient);
        if (value !== undefined) out[nutrient] = tidy(value);
    }
    if (out.vitaminD === undefined && byId.has(USDA_VITAMIN_D_IU)) out.vitaminD = tidy(byId.get(USDA_VITAMIN_D_IU)!.value / 40);
    return out;
}
const sentence = (text: string) => /[a-z]/.test(text) ? text : text.charAt(0) + text.slice(1).toLowerCase();
function portionsFrom(list: { label: string; quantity: unknown }[]) {
    const portions: Portion[] = [];
    for (const { label, quantity } of list) {
        const name = clean(label, 80).replace(/\s+/g, ' '), size = amount(quantity, 10000);
        if (name && size && !/not specified/i.test(name) && !portions.some(p => p.label.toLowerCase() === name.toLowerCase())) portions.push({ label: name, quantity: tidy(size) });
    }
    return portions.slice(0, 20);
}
export function usdaFood(row: any): Food | null {
    const id = Number(row?.fdcId), name = clean(row?.description, 200);
    if (!Number.isSafeInteger(id) || id <= 0 || !name) return null;
    const servingUnit = String(row.servingSizeUnit ?? '').toLowerCase(), basis = ['ml', 'mlt'].includes(servingUnit) ? 'ml' as const : 'g' as const;
    const serving = ['g', 'grm', 'ml', 'mlt'].includes(servingUnit) ? row.servingSize : undefined;
    const household = clean(row.householdServingFullText, 60).toLowerCase();
    const portions = portionsFrom([
        { label: household ? `1 serving (${household})` : '1 serving', quantity: serving },
        ...(Array.isArray(row.foodMeasures) ? row.foodMeasures : []).map((m: any) => ({ label: String(m?.disseminationText ?? ''), quantity: m?.gramWeight })),
        ...(Array.isArray(row.foodPortions) ? row.foodPortions : []).map((p: any) => {
            const unit = p?.measureUnit?.name && p.measureUnit.name !== 'undetermined' ? p.measureUnit.name : '';
            return { label: p?.portionDescription || [p?.amount ?? 1, unit, p?.modifier].filter(Boolean).join(' '), quantity: p?.gramWeight };
        }),
    ]);
    return { id: 'usda:' + id, name: sentence(name), brand: sentence(clean(row.brandName || row.brandOwner, 100)), source: 'usda', basis, per100: usdaAmounts(row.foodNutrients), portions };
}
export function openFoodFactsFood(product: any, code: string): Food | null {
    const name = clean(product?.product_name, 200), n = product?.nutriments;
    if (!name || !n || typeof n !== 'object') return null;
    const per100: Amounts = {}, kcal = amount(n['energy-kcal_100g'], 1000), kj = amount(n['energy-kj_100g'] ?? n.energy_100g, 4200);
    if (kcal !== undefined) per100.calories = tidy(kcal); else if (kj !== undefined) per100.calories = tidy(kj / 4.184);
    // Values "per 100 g" are always in grams, whatever unit the package uses.
    for (const [key, nutrient] of Object.entries(OFF_NAMES)) { const grams = amount(n[key + '_100g'], 100); if (grams !== undefined) per100[nutrient] = tidy(grams * PER_GRAM[NUTRIENTS[nutrient]]); }
    const unit = String(product.serving_quantity_unit ?? '').toLowerCase(), basis = unit === 'ml' || product.nutrition_data_per === '100ml' ? 'ml' as const : 'g' as const;
    const label = clean(product.serving_size, 60);
    return { id: 'off:' + code, name, brand: clean(String(product.brands ?? '').split(',')[0], 100), source: 'openfoodfacts', basis, per100, portions: portionsFrom([{ label: label ? `1 serving (${label})` : '1 serving', quantity: product.serving_quantity }]) };
}

/** A real retail barcode (EAN-8, UPC-A, EAN-13 or GTIN-14) with a correct check digit. */
export function barcode(input: unknown) {
    const code = clean(input, 20).replace(/[\s-]/g, '');
    if (!/^(\d{8}|\d{12,14})$/.test(code)) throw new DomainError('This barcode isn’t from a food package.');
    const digits = [...code].map(Number), check = digits.pop()!;
    const sum = digits.reverse().reduce((total, digit, index) => total + digit * (index % 2 ? 1 : 3), 0);
    if ((10 - sum % 10) % 10 !== check) throw new DomainError('This barcode couldn’t be read. Try again.');
    return code;
}
const sameProduct = (a: string, b: string) => a.replace(/\D/g, '').replace(/^0+/, '') === b.replace(/^0+/, '');

export type FoodSources = { usdaKey?: string; contact?: string; fetch?: typeof fetch };
const USDA = 'https://api.nal.usda.gov/fdc/v1/', OPEN_FOOD_FACTS = 'https://world.openfoodfacts.org/api/v2/product/';
const FILLER = new Set(['a', 'an', 'the', 'my', 'some', 'of', 'from', 'with', 'and', 'at', 'by', 'i', 'had', 'ate']);
const PLAIN = ['Foundation', 'SR Legacy', 'Survey (FNDDS)'];

export function foodSources({ usdaKey, contact, fetch: get = fetch }: FoodSources = {}) {
    // Without your own free key, USDA allows only a handful of lookups a day: enough to try it, not to use it.
    const key = usdaKey || 'DEMO_KEY', agent = 'HealthyTracking/1.0' + (contact ? ` (${contact.replace(/[^\x20-\x7e]|[()]/g, '')})` : '');
    async function ask(url: URL, init: RequestInit = {}): Promise<any> {
        let response: Response;
        try { response = await get(url, { ...init, redirect: 'error', signal: AbortSignal.timeout(8000), headers: { Accept: 'application/json', 'User-Agent': agent, ...init.headers } }); }
        catch { throw new DomainError('Food search can’t be reached right now. You can still add calories yourself.', 503); }
        if (response.status === 404) { await response.body?.cancel(); return null; }
        if (!response.ok) { await response.body?.cancel(); throw new DomainError(response.status === 429 ? 'Food search has reached its limit for now. Try again later, or add calories yourself.' : 'Food search isn’t working right now. You can still add calories yourself.', 503); }
        try { return await response.json(); } catch { throw new DomainError('Food search sent an answer that couldn’t be read.', 503); }
    }
    const usda = (path: string, body: unknown) => { const url = new URL(path, USDA); url.searchParams.set('api_key', key); return ask(url, { method: 'POST', body: JSON.stringify(body), headers: { 'Content-Type': 'application/json' } }); };
    const usdaSearch = async (query: string, dataType: string[], pageSize: number) => {
        const found = await usda('foods/search', { query, dataType, pageSize, requireAllWords: true });
        return (Array.isArray(found?.foods) ? found.foods : []) as any[];
    };
    const listed = (rows: any[]) => rows.map(usdaFood).filter((food): food is Food => !!food && food.per100.calories !== undefined);

    /** Plain foods first, then packages. */
    async function search(input: unknown): Promise<Food[]> {
        const typed = clean(input, 100).replace(/’/g, "'").replace(/[^\p{L}\p{N}\s%&'.,-]/gu, ' ').trim();
        // Every word has to match, so "pizza from Amy's" must not look for "from".
        const query = typed.split(/\s+/).filter(word => !FILLER.has(word.toLowerCase())).join(' ') || typed;
        if (query.length < 2) throw new DomainError('Type at least two letters.');
        const [plain, packages] = await Promise.all([usdaSearch(query, PLAIN, 15), usdaSearch(query, ['Branded'], 15)]);
        return [...listed(plain), ...listed(packages)];
    }
    /** Full records, with every household measure ("1 cup", "1 large"). */
    async function details(ids: string[], measuresOnly = false): Promise<Food[]> {
        const fdcIds = [...new Set(ids)].map(id => Number(id.match(/^usda:(\d{1,10})$/)?.[1])).filter(Boolean).slice(0, 20);
        if (!fdcIds.length) return [];
        const rows = await usda('foods', { fdcIds, format: 'full', ...(measuresOnly && { nutrients: [208] }) });
        return (Array.isArray(rows) ? rows : []).map(usdaFood).filter((food): food is Food => !!food);
    }
    async function openFoodFacts(code: string) {
        const url = new URL(code, OPEN_FOOD_FACTS);
        url.searchParams.set('fields', 'product_name,brands,serving_size,serving_quantity,serving_quantity_unit,nutrition_data_per,nutriments');
        const found = await ask(url);
        return found?.product ? openFoodFactsFood(found.product, code) : null;
    }
    async function byBarcode(input: unknown): Promise<Food | null> {
        const code = barcode(input);
        const [open, packages] = await Promise.allSettled([openFoodFacts(code), usdaSearch(code.replace(/^0+/, ''), ['Branded'], 5)]);
        const candidates = [open.status === 'fulfilled' ? open.value : null, packages.status === 'fulfilled' ? usdaFood(packages.value.find(row => sameProduct(String(row?.gtinUpc ?? ''), code))) : null].filter((food): food is Food => !!food);
        // The first record with calories and all three macros; otherwise whichever knows calories.
        const complete = candidates.find(({ per100: p }) => [p.calories, p.protein, p.carbs, p.fat].every(v => v !== undefined));
        const best = complete ?? candidates.find(food => food.per100.calories !== undefined) ?? null;
        if (!best && open.status === 'rejected' && packages.status === 'rejected') throw open.reason;
        return best;
    }
    // USDA lists dishes before plain foods, so "Rice, white, raw" can be 40 answers down.
    const plain = async (query: string) => listed(await usdaSearch(query, PLAIN, 100));
    return { search, details, byBarcode, plain };
}

// Recipe calories ------------------------------------------------------------
// A first guess for each ingredient. The app shows every guess, and the person
// can change the food or the weight before anything is saved.
export type EstimatedLine = { ingredientId: string; status: 'counted' | 'noAmount' | 'noFood' | 'unclearAmount'; food: Food | null; grams: number | null; choices: Food[] };

const NOISE = new Set(['a', 'an', 'the', 'of', 'and', 'or', 'with', 'for', 'to', 'in', 'taste', 'fresh', 'freshly', 'finely', 'roughly', 'thinly', 'coarsely', 'chopped', 'diced', 'minced', 'sliced', 'grated', 'shredded', 'crushed', 'peeled', 'trimmed', 'halved', 'quartered', 'cubed', 'softened', 'melted', 'room', 'temperature', 'optional', 'plus', 'more', 'extra', 'large', 'medium', 'small', 'whole', 'organic', 'good', 'quality', 'about', 'packed', 'divided', 'garnish', 'serving', 'cold', 'warm', 'hot', 'floret', 'fillet', 'filet', 'boneless', 'skinless']);
const singular = (word: string) => word.length > 3 && !/(ss|us)$/.test(word) ? word.replace(/ies$/, 'y').replace(/(tomato|potato)es$/, '$1').replace(/(ch|sh|x)es$/, '$1').replace(/s$/, '') : word;
const words = (text: string) => text.toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g, '').match(/[a-z]+/g)?.map(singular) ?? [];
export const searchWords = (name: string) => words(name.replace(/\([^)]*\)/g, ' ')).filter(word => !NOISE.has(word) && word.length > 1).slice(0, 5);

const COOKED = ['cooked', 'boiled', 'roasted', 'fried', 'baked', 'grilled', 'braised', 'stewed', 'steamed', 'broiled', 'canned', 'dried', 'dry', 'frozen', 'pickled', 'smoked', 'toasted', 'puffed', 'glutinous', 'omelet', 'scrambled'];
const UNLIKELY = ['babyfood', 'baby', 'restaurant', 'fast', 'infant', 'formula', 'imitation', 'substitute', 'snack', 'candy', 'flavored', 'flavor', 'flour', 'mix', 'breaded', 'breading', 'malted', 'salad', 'sandwich', 'cake', 'cookie', 'cracker', 'candies', 'soup', 'sauce', 'dessert', 'shake', 'powder', 'dehydrated', 'condensed', 'evaporated', 'sweetened', 'reduced', 'light', 'human', 'lunchmeat', 'deli', 'rotisserie', 'stuffed', 'tender', 'replacement', 'tub', 'supplement', 'chocolate', 'restaurant', 'patty', 'nugget', 'sushi', 'juice', 'oil', 'chip', 'bread', 'dressing', 'spread', 'pie', 'muffin'];
/** Words USDA adds that say nothing against a food: "NFS" is its everyday version. */
const PLAIN_WORDS = new Set(['raw', 'uncooked', 'nfs', 'boneless', 'skinless', 'broiler', 'fryer', 'or', 'and', 'only', 'mature', 'fish', 'crustacean', 'whole', 'plain', 'flesh', 'skin', 'unprepared']);
/** What cooks write, in the words USDA lists it under. */
const LISTED_AS: [RegExp, string][] = [
    [/\bbell pepper\b/, 'sweet pepper'], [/^bread$/, 'white bread'], [/^coconut milk$/, 'coconut milk cooking'],
    [/\b(spaghetti|penne|linguine|fettuccine|rigatoni|fusilli|macaroni|farfalle)\b(?!.*\b(squash|sauce)\b)/, 'pasta dry'], [/^pasta$/, 'pasta dry']
];
function listedName({ name, unit }: Pick<IngredientLine, 'name' | 'unit'>) {
    const text = searchWords(name).join(' ');
    if (!text) return '';
    // A can of beans is cooked beans, with a third of the calories of dry ones.
    return unitInfo(unit)[0] === 'package:can' ? text.replace(/ ?canned\b/, '') + ' canned' : LISTED_AS.reduce((text, [pattern, usual]) => text.replace(pattern, usual), text);
}
/** Closest plain food: covers the ingredient's words, starts with them, adds little else, and is raw unless the recipe says otherwise. */
export const rankFoods = (name: string, foods: Food[]) => scoredFoods(name, foods).map(({ food }) => food);
function scoredFoods(name: string, foods: Food[]) {
    const wanted = searchWords(name), asked = new Set(words(name));
    if (asked.has('broth') || asked.has('stock')) asked.add('soup');
    const score = (food: Food) => {
        const has = words(food.name), found = wanted.filter(word => has.includes(word)).length;
        let points = found * 10 - has.filter(word => !wanted.includes(word) && !PLAIN_WORDS.has(word)).length;
        if (wanted.includes(['fish', 'crustacean'].includes(has[0]) ? has[1] : has[0])) points += 4;
        if (has.includes('raw') || has.includes('uncooked')) points += 3;
        else if (has.includes('nfs') || has.includes('plain')) points += 1;
        if (has.includes('with') || has.includes('no')) points -= 3;
        for (const word of [...COOKED, ...UNLIKELY]) if (has.includes(singular(word)) && !asked.has(singular(word))) points -= UNLIKELY.includes(word) ? 12 : 4;
        return points;
    };
    return foods.map((food, index) => ({ food, index, points: score(food) })).filter(({ food }) => wanted.some(word => words(food.name).includes(word)))
        .sort((a, b) => b.points - a.points || a.index - b.index);
}

const LIQUID = /\b(water|milk|broth|stock|juice|wine|vinegar|beer|coffee|tea|cream|soy sauce|fish sauce|mirin|sake)\b/i;
const portionCount = (label: string) => { const match = label.trim().match(/^(\d+(?:\.\d+)?)\s+(.*)$/); return match && Number(match[1]) > 0 ? { count: Number(match[1]), rest: match[2].toLowerCase() } : { count: 1, rest: label.trim().toLowerCase() }; };
/** Weight of an ingredient line, using the food's own household measures. Null when it would be a guess. */
export function gramsOf(line: Pick<IngredientLine, 'name' | 'amount' | 'unit' | 'note' | 'raw'>, food: Food): number | null {
    if (line.amount === null) return null;
    const [kind, factor] = unitInfo(line.unit);
    if (kind === 'mass') return tidy(line.amount * factor);
    const measures = food.portions.map(portion => ({ ...portionCount(portion.label), quantity: portion.quantity }));
    if (kind === 'volume') {
        const said = new Set(words([line.name, line.note, line.raw].join(' '))), cups = measures.flatMap(({ count, rest, quantity }) => {
            const unit = rest.match(/^(fl oz|cups?|tbsp|tablespoons?|tsp|teaspoons?|ml)\b/)?.[1], info = unit ? unitInfo(unit) : null;
            return info?.[0] === 'volume' ? [{ grams: tidy(line.amount! * factor * quantity / (count * info[1])), fits: words(rest.slice(unit!.length)).some(word => said.has(word)) }] : [];
        });
        // "1 cup, shredded" beats "1 cup, diced" for shredded cheese.
        const cup = cups.find(({ fits }) => fits) ?? cups[0];
        if (cup) return cup.grams;
        return food.basis === 'ml' || LIQUID.test(line.name) ? tidy(line.amount * factor) : null;
    }
    const find = (pattern: RegExp) => measures.find(m => pattern.test(m.rest));
    const named = kind.startsWith('package:') ? kind.slice(8) : '';
    if (named) { const match = find(new RegExp('\\b' + named.replace(/[^a-z ]/g, '') + 's?\\b')); return match && named.replace(/[^a-z ]/g, '') ? tidy(line.amount * match.quantity / match.count) : null; }
    const text = [line.name, line.note, line.raw].join(' ').toLowerCase(), size = ['extra large', 'large', 'medium', 'small'].find(word => new RegExp('\\b' + word + '\\b').test(text));
    const nouns = searchWords(line.name), cut = text.match(/\b(fillet|steak|breast|thigh|drumstick|chop)s?\b/)?.[1];
    const match = (size && find(new RegExp('^' + size + '\\b|\\b' + size + '\\b'))) || (cut && find(new RegExp('\\b' + cut + '\\b'))) || find(/^(medium|regular|whole|each|item|fruit|piece|unit)\b(?!\/)/) || find(/\bmedium\b/) || (/\beggs?\b/.test(text) && find(/\blarge\b/)) || measures.find(m => nouns.includes(words(m.rest)[0]));
    return match ? tidy(line.amount * match.quantity / match.count) : null;
}

export async function estimateRecipe(ingredients: IngredientLine[], sources: Pick<ReturnType<typeof foodSources>, 'plain' | 'details'>): Promise<EstimatedLine[]> {
    const names = [...new Set(ingredients.map(line => listedName(line)).filter(Boolean))].slice(0, 40), found = new Map<string, { food: Food; points: number }[]>();
    // A few at a time, so one recipe doesn't use up the hour's lookups in a burst.
    const queue = [...names];
    await Promise.all(Array.from({ length: 4 }, async () => {
        for (let name = queue.shift(); name; name = queue.shift()) {
            let foods = scoredFoods(name, await sources.plain(name));
            const terms = name.split(' ');
            // "boneless skinless chicken thigh" may only be listed as "chicken thigh".
            if (!foods.length && terms.at(-1) === 'canned') foods = scoredFoods(name, await sources.plain(terms.slice(0, -1).join(' ')));
            else if (!foods.length && terms.length > 2) foods = scoredFoods(name, await sources.plain(terms.slice(-2).join(' ')));
            found.set(name, foods.slice(0, 6));
        }
    }));
    // Foods that match about as well as the best one. If its record has no cup or piece, the next one's may.
    const lines = ingredients.map(line => {
        const scored = found.get(listedName(line)) ?? [];
        return { line, choices: scored.map(({ food }) => food), close: scored.filter(({ points }) => points >= scored[0].points - 5).map(({ food }) => food) };
    });
    // Household measures come with the full records: one request for every 20 foods. A weight needs none.
    const wanted = [...new Set(lines.filter(({ line }) => line.amount !== null && unitInfo(line.unit)[0] !== 'mass').flatMap(({ close }) => close.map(food => food.id)))], full = new Map<string, Food>();
    const batches = Array.from({ length: Math.ceil(wanted.length / 20) }, (_, i) => wanted.slice(i * 20, i * 20 + 20));
    // Asking for one nutrient keeps the answer small: full lab records can take longer than we wait. A batch that fails only leaves its weights unclear.
    const answers = await Promise.allSettled(batches.map(ids => sources.details(ids, true))), failed = answers.find(answer => answer.status === 'rejected');
    if (failed && !answers.some(answer => answer.status === 'fulfilled')) throw failed.reason;
    for (const answer of answers) if (answer.status === 'fulfilled') for (const food of answer.value) full.set(food.id, food);
    const measured = (food: Food): Food => { const portions = full.get(food.id)?.portions; return portions?.length ? { ...food, portions } : food; };
    return lines.map(({ line, choices, close }) => {
        const foods = close.map(measured), food = foods.find(food => gramsOf(line, food) !== null) ?? foods[0] ?? null;
        const all = food ? [food, ...choices.filter(choice => choice.id !== food.id)] : [];
        if (!food) return { ingredientId: line.id, status: 'noFood', food: null, grams: null, choices: all };
        if (line.amount === null) return { ingredientId: line.id, status: 'noAmount', food, grams: null, choices: all };
        const grams = gramsOf(line, food);
        return { ingredientId: line.id, status: grams === null ? 'unclearAmount' : 'counted', food, grams, choices: all };
    });
}
