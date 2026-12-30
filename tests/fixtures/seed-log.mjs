// Fills the local UI fixture with two weeks of made-up food, water, weight and plans, for looking at the iPhone app.
const base = process.env.COOKBOOK_FIXTURE_URL ?? 'http://127.0.0.1:54321';
const call = async (path, body, token) => {
    const answer = await fetch(base + path, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(token && { Authorization: 'Bearer ' + token }) }, body: JSON.stringify(body) });
    const text = await answer.text();
    if (!answer.ok) throw new Error(path + ' ' + answer.status + ' ' + text);
    return text ? JSON.parse(text) : null;
};
const { access_token: token } = await call('/auth/v1/token?grant_type=password', { email: 'qa@example.test', password: 'local-qa-password' });

const at = (back, hour) => { const date = new Date(); date.setDate(date.getDate() - back); date.setHours(hour, 5, 0, 0); return date > new Date() ? new Date() : date; };
const day = back => { const date = new Date(); date.setDate(date.getDate() - back); return [date.getFullYear(), String(date.getMonth() + 1).padStart(2, '0'), String(date.getDate()).padStart(2, '0')].join('-'); };
const changes = [];
const add = (kind, back, hour, data) => changes.push({ id: crypto.randomUUID(), kind, day: day(back), changedAt: at(back, hour).toISOString(), data: { ...data, loggedAt: at(back, hour).toISOString() } });
const food = (back, hour, meal, name, portion, count, calories, carbs, fat, protein, more = {}) =>
    add('food', back, hour, { name, meal, portion, count, amounts: { calories, carbs, fat, protein, fiber: Math.round(carbs / 9), sodium: calories }, foodID: 'sample:' + name, ...more });

for (let back = 0; back < 14; back++) {
    // The sizes differ a little from day to day.
    const size = [1, 0.95, 1.1, 0.9, 1.15, 1, 1.05][back % 7], n = value => Math.round(value * size);
    food(back, 7, 'breakfast', 'Greek yogurt, plain', '1 cup', 1, 150, 9, 5, 18, { brand: 'Fage' });
    food(back, 7, 'breakfast', 'Blueberries', '½ cup', 1, 42, 11, 0.2, 0.5);
    food(back, 7, 'breakfast', 'Granola', '½ cup', 1, 220, 31, 7, 6);
    if (back % 3 === 1) food(back, 12, 'lunch', 'Turkey sandwich', '1 sandwich', 1, n(480), n(46), n(17), n(32));
    else add('food', back, 12, { name: 'Chicken burrito bowl', meal: 'lunch', portion: '1 bowl', count: 1, estimated: true, amounts: { calories: n(545), carbs: n(58), fat: n(18), protein: n(38) } });
    food(back, 12, 'lunch', 'Apple', '1 medium', 1, 95, 25, 0.3, 0.5);
    food(back, 15, 'snack', 'Protein bar', '1 bar', 1, 210, 20, 7, 17);
    if (back > 0) {
        food(back, 19, 'dinner', 'Salmon, Atlantic, cooked', '3 oz', 2, n(350), 0, n(21), n(38));
        food(back, 19, 'dinner', 'White rice, cooked', '1 cup', 1.5, n(308), n(67), n(0.6), n(6.4));
        food(back, 19, 'dinner', 'Broccoli, steamed', '1 cup', 1, 55, 11, 0.6, 3.7);
        add('food', back, 21, { name: 'Dark chocolate', meal: 'snack', amounts: { calories: n(170) } });
    }
    for (let glass = 0; glass < 5; glass++) add('drink', back, 8 + glass * 2, { name: 'Water', milliliters: 236.59, countsAsWater: true, amounts: {} });
    if (back % 2 === 0) add('exercise', back, 7, { name: 'Run', minutes: 32, calories: 310, effort: 'medium' });
}
for (const [back, kilograms] of [[29, 79.0], [26, 78.8], [23, 78.9], [20, 78.5], [17, 78.6], [14, 78.3], [11, 78.4], [8, 78.1], [5, 78.0], [2, 77.8], [0, 77.75]]) add('weight', back, 7, { kilograms });
const values = { calories: 2090, carbs: 270, fat: 80, protein: 150, fiber: 30, sodium: 2300, water: 1892.7, steps: 8000, weight: 74.84, countsExercise: 1 };
for (let start = 0; start < changes.length; start += 100)
    await call('/rest/v1/rpc/sync_health_log', { changes: changes.slice(start, start + 100), new_goals: start ? null : { changedAt: new Date().toISOString(), values }, since: 0 }, token);

const command = (type, payload) => call('/functions/v1/cookbook/command', { type, id: crypto.randomUUID(), response: 'delta', payload }, token);
const plan = ['turkey-chili', 'chicken-tikka-bowls', 'salmon-with-green-beans', 'lentil-curry', 'beef-and-broccoli'];
for (const [index, recipeId] of plan.entries()) await command('plan.save', { date: day(-index), slot: 'Dinner', kind: 'cook', recipeId, cookServings: 4, eatServings: 1 });
for (const [name, amount, unit, group] of [['Tomatoes', 2, 'lb', 'Produce'], ['Spinach', 1, 'bag', 'Produce'], ['Yellow onions', 3, '', 'Produce'], ['Chicken thighs', 2, 'lb', 'Meat and fish'], ['Red lentils', 1, 'lb', 'Pantry']])
    await command('shopping.save', { name, amount, unit, group });
console.log('Added', changes.length, 'log entries,', plan.length, 'planned dinners and 5 groceries.');
