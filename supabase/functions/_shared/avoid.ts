import { clean, type Recipe } from './domain.ts';

// Leaves out recipes with something a person doesn't eat, by the names of the
// ingredients. That is a help with choosing, not an allergy check: a sauce or a
// packaged food can hold more than its name says, and the app tells people so.
const MEAT = 'chicken|beef|pork|bacon|ham|turkey|lamb|veal|duck|steak|sausages?|chorizo|pepperoni|prosciutto|pancetta|salami|mince|brisket|spare ribs|short ribs|pork ribs|beef ribs|baby back ribs|meatballs?|hamburgers?|meat|spam|gelatine?|lard|bison|venison|hot dogs?';
const SHELLFISH = 'shrimps?|prawns?|crabs?|crabmeat|lobsters?|scallops?|clams?|mussels?|oysters?|crawfish|squid|calamari|octopus|shellfish';
const FISH = 'fish|salmon|tuna|cod|tilapia|halibut|trout|anchov(?:y|ies)|sardines?|mackerel|sea bass|snapper|swordfish|mahi|haddock|worcestershire(?: sauce)?';
const DAIRY = '(?<!coconut |almond |oat |soy |rice |cashew )milk|(?<!peanut |almond |cashew |nut |cocoa |apple |vegan )butter(?! lettuce| beans?)|buttermilk|(?<!coconut |vegan )cream(?! of tartar)|cheese|parmesan|mozzarella|cheddar|feta|ricotta|gruyere|mascarpone|(?<!coconut |soy )yogh?urt|half and half|half-and-half|ghee|whey|creme fraiche|paneer';
const EGGS = 'eggs?|egg (?:yolks?|whites?)|mayonnaise|mayo';
const GROUPS: Record<string, string> = {
    pork: 'pork|bacon|ham|chorizo|pepperoni|prosciutto|pancetta|salami|lard',
    beef: 'beef|steak|brisket|veal|sirloin|ribeye|chuck roast',
    fish: FISH, shellfish: SHELLFISH, dairy: DAIRY, eggs: EGGS,
    nuts: 'nuts?|almonds?|walnuts?|pecans?|cashews?|pistachios?|hazelnuts?|macadamias?|pine nuts?|pesto|praline|marzipan|nutella',
    peanuts: 'peanuts?|satay',
    gluten: '(?<!almond |rice |corn |coconut |tapioca |chickpea |oat |cassava |potato |gluten-free |gluten free )flour|bread|breadcrumbs?|panko|(?<!gluten-free |gluten free )(?:pasta|spaghetti|penne|macaroni|linguine|fettuccine|lasagn[ae]|orzo|rigatoni)|(?<!rice |glass )noodles?|ramen|couscous|bulgur|barley|rye|farro|seitan|soy sauce|baguettes?|buns?|pitas?|flour tortillas?|pizza dough|puff pastry|crackers?|wheat|semolina',
    soy: 'soy|soy sauce|tofu|tempeh|edamame|miso|tamari',
    vegetarian: [MEAT, FISH, SHELLFISH].join('|'),
    vegan: [MEAT, FISH, SHELLFISH, DAIRY, EGGS, 'honey'].join('|'),
};
const escape = (word: string) => word.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const folded = (value: string) => value.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[’]/g, "'");
/** The words themselves, for telling Claude. "vegetarian" and "vegan" describe what is wanted, the rest what isn't. */
export const avoidList = (input: unknown) => [...new Set((Array.isArray(input) ? input : []).map(word => clean(folded(String(word)), 40)).filter(Boolean))].slice(0, 30);

/** True for a recipe that names one of these foods. */
export function avoiding(input: unknown): (recipe: Pick<Recipe, 'title' | 'ingredients'>) => boolean {
    const words = avoidList(input);
    if (!words.length) return () => false;
    // Someone may write "mushrooms" where a recipe says "mushroom", or the reverse.
    const own = (word: string) => word.endsWith('ies') ? escape(word.slice(0, -3)) + '(?:y|ies)' : word.endsWith('oes') ? escape(word.slice(0, -2)) + '(?:es)?' : escape(word.endsWith('s') && !word.endsWith('ss') ? word.slice(0, -1) : word) + '(?:e?s)?';
    const pattern = new RegExp('\\b(?:' + words.map(word => Object.hasOwn(GROUPS, word) ? GROUPS[word] : own(word)).join('|') + ')\\b');
    return recipe => pattern.test(folded(recipe.title)) || recipe.ingredients.some(line => pattern.test(folded(line.name)));
}
