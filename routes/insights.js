// routes/insights.js
// Optional "street reality" questions shown after someone picks a path.
//   POST /api/insights   { visitor_id, path_type?, language?, answers: [...] }
// Answers are validated against an allow-list (below), so nothing arbitrary is
// stored. One row per (visitor, question); answering again updates it.
// Anyone may answer (guests too). If a valid login token is sent, user_id is
// recorded; a bad/expired token is simply ignored, never an error.

const express   = require('express');
const rateLimit = require('express-rate-limit');
const db        = require('../db');
const { verifyAccessToken } = require('../utils/jwt');

const router = express.Router();

// The same keys the website uses. Keep in sync with src/data/streetQuestions.ts.
const QUESTIONS = {
    why_fail:        { type: 'choice', max: 2, options: ['no_capital', 'competition', 'bad_location', 'no_skills', 'no_records', 'credit_unpaid', 'high_costs', 'other'] },
    why_not_start:   { type: 'choice', max: 2, options: ['no_money', 'fear_loss', 'dont_know_how', 'no_place', 'family_pressure', 'licences', 'no_idea', 'other'] },
    startup_money:   { type: 'choice', max: 2, options: ['savings', 'family_friends', 'group', 'loan', 'mobile_loan', 'other'] },
    daily_challenge: { type: 'choice', max: 2, options: ['customers', 'stock_prices', 'cashflow', 'staff', 'utilities', 'fees', 'other'] },
    what_would_help: { type: 'choice', max: 2, options: ['capital', 'training', 'market_info', 'mentor', 'suppliers', 'safe_place', 'other'] },
    street_truth:    { type: 'text' },
};
const MAX_ANSWERS = Object.keys(QUESTIONS).length;
const TEXT_MAX = { other: 200, text: 300 };

const insightsLimiter = rateLimit({
    windowMs: 15 * 60 * 1000,
    max: 40,
    standardHeaders: true,
    legacyHeaders: false,
    message: { error: 'Too many answers sent. Please try again later.' },
});

function cleanText(v, max) {
    if (typeof v !== 'string') return null;
    // strip control characters, collapse whitespace, trim, cap length
    const t = v.replace(/[\u0000-\u001F\u007F]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max);
    return t || null;
}

function optionalUserId(req) {
    const h = req.headers['authorization'];
    if (!h || !h.startsWith('Bearer ')) return null;
    try {
        const p = verifyAccessToken(h.split(' ')[1]);
        return Number.isInteger(p.userId) ? p.userId : null;
    } catch {
        return null;
    }
}

router.post('/', insightsLimiter, async (req, res) => {
    const { visitor_id, path_type, language, answers } = req.body || {};

    if (typeof visitor_id !== 'string' || !/^[A-Za-z0-9_-]{16,64}$/.test(visitor_id)) {
        return res.status(400).json({ error: 'Invalid visitor id.' });
    }
    if (!Array.isArray(answers) || answers.length === 0 || answers.length > MAX_ANSWERS) {
        return res.status(400).json({ error: 'Send between 1 and ' + MAX_ANSWERS + ' answers.' });
    }
    const path = path_type === 'A' || path_type === 'B' ? path_type : null;
    const lang = language === 'sw' ? 'sw' : language === 'en' ? 'en' : null;

    const rows = [];
    const seen = new Set();
    for (const a of answers) {
        const q = a && QUESTIONS[a.question_key];
        if (!q) return res.status(400).json({ error: 'Unknown question.' });
        if (seen.has(a.question_key)) return res.status(400).json({ error: 'Duplicate question in one request.' });
        seen.add(a.question_key);

        if (q.type === 'text') {
            const text = cleanText(a.text, TEXT_MAX.text);
            if (!text) continue;                       // empty = skipped, store nothing
            rows.push([a.question_key, null, text]);
            continue;
        }

        const choices = Array.isArray(a.choices) ? [...new Set(a.choices)] : [];
        if (choices.length === 0) continue;            // nothing picked = skipped
        if (choices.length > q.max || !choices.every(c => q.options.includes(c))) {
            return res.status(400).json({ error: 'Invalid choice for ' + a.question_key + '.' });
        }
        const text = choices.includes('other') ? cleanText(a.text, TEXT_MAX.other) : null;
        rows.push([a.question_key, choices.join(','), text]);
    }

    if (rows.length === 0) return res.status(200).json({ saved: 0 });   // everything skipped

    const userId = optionalUserId(req);
    try {
        for (const [key, choice, text] of rows) {
            await db.query(
                `INSERT INTO street_insights
                    (visitor_id, user_id, path_type, question_key, answer_choice, answer_text, language)
                 VALUES (?, ?, ?, ?, ?, ?, ?)
                 ON DUPLICATE KEY UPDATE
                    answer_choice = VALUES(answer_choice),
                    answer_text   = VALUES(answer_text),
                    path_type     = VALUES(path_type),
                    language      = VALUES(language),
                    user_id       = COALESCE(VALUES(user_id), user_id)`,
                [visitor_id, userId, path, key, choice, text, lang]
            );
        }
        return res.status(200).json({ saved: rows.length });
    } catch (err) {
        console.error('Could not save street insights:', err.message);
        // This data is optional: never make the visitor's session fail because of it.
        return res.status(500).json({ error: 'Could not save your answers right now.' });
    }
});

module.exports = router;
