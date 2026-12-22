// routes/consultant.js
// POST /api/consultant/analyze
//
// Takes a completed advisory result (Path A or a chosen Path B
// recommendation) and asks an LLM to explain WHY it will/won't work at
// 3/6/12 months, given both the model's own factors (location,
// saturation, capital, sector) AND real-world factors the model never
// saw (seasonality, competition behavior, supply chains, regulation,
// weather/rainy season effects on foot traffic, etc.), then gives
// concrete first-30-days initiatives and general supplier guidance.
//
// Uses Groq's free API (OpenAI-compatible) — sign up at console.groq.com,
// get a free API key, set GROQ_API_KEY in .env. No cost at reasonable
// volumes for a capstone project's usage level.
//
// MODEL: groq/compound and groq/compound-mini were DECOMMISSIONED by Groq on
// 21 Sep 2026 (requests now return errors). This route now uses
// openai/gpt-oss-120b, Groq's recommended replacement, which has built-in
// "browser_search" for live web search. The model id is read from the
// GROQ_MODEL environment variable so the next Groq retirement is a settings
// change on Render, not a code change.
//   - browser_search cannot be combined with Groq's strict JSON mode, so the
//     reply is requested as JSON in the prompt and parsed defensively.
//   - If search is unavailable, the route retries WITHOUT search and says so;
//     it never lets the model invent named competitors from memory.

const express = require('express');
const axios = require('axios');
const rateLimit = require('express-rate-limit');
require('dotenv').config();

const router = express.Router();

const GROQ_API_KEY = process.env.GROQ_API_KEY;
const GROQ_URL = process.env.GROQ_URL || 'https://api.groq.com/openai/v1/chat/completions';
const GROQ_MODEL = process.env.GROQ_MODEL || 'openai/gpt-oss-120b';
const GROQ_BASE = GROQ_URL.replace(/\/chat\/completions\/?$/, '');
const FALLBACK_MODELS = ['openai/gpt-oss-120b', 'openai/gpt-oss-20b'];

// The model actually in use. Starts as GROQ_MODEL and is switched automatically
// if Groq reports that model as missing/retired (see pickWorkingModel). Kept in
// memory only: a restart begins again from GROQ_MODEL.
let activeModel = GROQ_MODEL;

const MODEL_PROBLEM_CODES = [
  'model_not_found', 'model_decommissioned', 'model_terms_required',
  'model_permission_blocked_org', 'model_permission_blocked_project',
];

function isModelProblem(err) {
  const status = err.response?.status;
  const code = err.response?.data?.error?.code;
  return status === 404 || MODEL_PROBLEM_CODES.includes(code);
}

async function listModels() {
  const r = await axios.get(`${GROQ_BASE}/models`, {
    headers: { Authorization: `Bearer ${GROQ_API_KEY}` },
    timeout: 10000,
  });
  return (r.data?.data || []).map((m) => m.id).filter(Boolean);
}

// Asks Groq which models THIS key can use and returns the best chat model that
// is not `avoid`. Speech, guard and retired "compound" systems are skipped.
async function pickWorkingModel(avoid) {
  const ids = await listModels();
  const chat = ids.filter((id) => !/whisper|tts|orpheus|guard|safeguard|embed|compound/i.test(id));
  const candidates = [GROQ_MODEL, ...FALLBACK_MODELS, ...chat].filter(
    (m, i, a) => m && a.indexOf(m) === i && m !== avoid && chat.includes(m)
  );
  return candidates[0] || null;
}

// Diagnostics: open /api/consultant/status in a browser to see, without
// exposing any secret, what Groq says about this key and model.
const statusLimiter = rateLimit({ windowMs: 15 * 60 * 1000, max: 20, standardHeaders: true, legacyHeaders: false });
router.get('/status', statusLimiter, async (req, res) => {
  const out = {
    key_present: Boolean(GROQ_API_KEY),
    configured_model: GROQ_MODEL,
    active_model: activeModel,
    models_available: null,
    test: null,
  };
  if (!GROQ_API_KEY) {
    return res.status(200).json({ ...out, test: { ok: false, message: 'GROQ_API_KEY is not set on the server.' } });
  }
  try { out.models_available = await listModels(); }
  catch (e) { out.models_available = { error: e.response?.status || e.code || e.message }; }
  try {
    await axios.post(GROQ_URL, {
      model: activeModel,
      messages: [{ role: 'user', content: 'Reply with the single word OK.' }],
      max_completion_tokens: 64,
      reasoning_effort: 'low',
    }, {
      headers: { Authorization: `Bearer ${GROQ_API_KEY}`, 'Content-Type': 'application/json' },
      timeout: 20000,
    });
    out.test = { ok: true };
  } catch (e) {
    out.test = {
      ok: false,
      status: e.response?.status || null,
      code: e.response?.data?.error?.code || e.code || null,
      message: String(e.response?.data?.error?.message || e.message).slice(0, 300),
    };
  }
  return res.status(200).json(out);
});

function buildPrompt({ activity, sector, district, ward, capital_tzs, monthly_profit,
                        success_chance, existing_similar_businesses_in_area, roi_percent,
                        breakeven_months, language }, searchEnabled = true) {
  const languageInstruction = language === 'sw'
    ? 'Respond entirely in Swahili (Kiswahili) — every string value in the JSON must be in Swahili, not English.'
    : 'Respond entirely in English.';
  return `You are a business advisor for Dar es Salaam, Tanzania SMEs. A person has been
recommended this business:

Activity: ${activity}
Sector: ${sector}
Location: ${ward ? ward + ', ' : ''}${district}, Dar es Salaam
Starting capital: TZS ${Number(capital_tzs).toLocaleString()}
Model-predicted monthly profit: TZS ${Number(monthly_profit).toLocaleString()}
Model-predicted success category: ${success_chance}
Existing similar businesses already in this area (from census/registry data): ${existing_similar_businesses_in_area}
${roi_percent ? `Predicted annual ROI: ${roi_percent}%` : ''}
${breakeven_months ? `Predicted breakeven: ${breakeven_months} months` : ''}

The prediction above was generated from historical business-registry and census data
(location, capital tier, sector saturation). It does NOT account for real-world factors
like seasonality, competitor behavior, supplier reliability, regulatory changes, weather/
rainy-season effects on foot traffic, or currency/import cost shifts.

${searchEnabled
  ? `Before answering, use your web search tool to look for REAL, currently-listed businesses
doing "${activity}" (or the closest matching category) in or near ${ward ? ward + ', ' : ''}${district},
Dar es Salaam — e.g. via Google Maps/Places listings, TripAdvisor, local directories, or
news articles that name specific operators in that area. You are looking for concrete
examples of the competition this person would actually encounter, not a generic industry
description.`
  : `Live web search is NOT available for this request. Do not name any specific competing
business, address or rating — you cannot verify them. Describe the competitive landscape in
general terms only.`}

${languageInstruction}

Respond in JSON only, matching this exact structure, no markdown fences, no preamble:
{
  "three_month_outlook": "2-3 sentences on what's realistic in the first 3 months, referencing BOTH the model's factors (saturation/location/capital) and at least one real-world factor the model can't see",
  "six_month_outlook": "2-3 sentences, same approach, focused on what typically changes by month 6 for this type of business in Dar es Salaam",
  "twelve_month_outlook": "2-3 sentences on the one-year picture, being honest about risks not captured in the data",
  "first_30_days": ["4-6 short, concrete, ordered first steps to actually launch this specific business in this specific location"],
  "supplier_guidance": "2-3 sentences of GENERAL guidance on what type of suppliers/wholesalers this business typically needs and where in Dar es Salaam that category of supplier is commonly found (e.g. Kariakoo for general retail goods) — do not name specific company names, since you cannot verify current, real, operating suppliers",
  "risk_factors_outside_the_model": ["3-4 short bullet points naming specific real-world risks NOT captured by location/capital/saturation data alone"],
  "real_world_competition": [${searchEnabled
    ? `"3-5 items. Each item should name a REAL business you found via web search that this person would realistically compete with in or near this area, with a short note on what makes it relevant (e.g. 'XYZ Electronics, Kariakoo — established phone-accessories retailer with strong foot traffic'). If your search genuinely turns up nothing specific and verifiable for this exact activity/area, do NOT invent a business name — instead return a SINGLE item honestly stating that no specific verifiable listings were found for this area and describing the general competitive landscape from whatever your search did surface. Never fabricate a business name, address or rating."`
    : `"Exactly ONE item: state honestly that live web search was unavailable, so no specific competitors are named, then describe the general competitive landscape for this activity in this area in 1-2 sentences. Never name a specific business."`}]
}`;
}

router.post('/analyze', async (req, res) => {
  const isSw = req.body?.language === 'sw';

  if (!GROQ_API_KEY) {
    return res.status(503).json({
      error: isSw
        ? 'Mshauri wa AI bado hajawekwa. Ongeza GROQ_API_KEY kwenye .env ya backend (funguo bila malipo kutoka console.groq.com).'
        : 'AI consultant is not configured yet. Add GROQ_API_KEY to the backend .env (free key from console.groq.com).'
    });
  }

  const {
    activity, sector, district, ward, capital_tzs, monthly_profit,
    success_chance, existing_similar_businesses_in_area, roi_percent, breakeven_months,
    language,
  } = req.body;

  if (!activity || !district || capital_tzs == null || monthly_profit == null) {
    return res.status(400).json({
      error: isSw
        ? 'Taarifa zinazohitajika hazipo: activity, district, capital_tzs, monthly_profit.'
        : 'Missing required fields: activity, district, capital_tzs, monthly_profit.'
    });
  }

  // Builds the request. With search ON the model may run a browser_search tool
  // loop before answering, which needs more headroom than a plain call.
  function buildRequest(searchEnabled) {
    const body = {
      model: activeModel,
      messages: [
        {
          role: 'system',
          content: (searchEnabled
            ? 'You are a precise, honest business advisor with live web search. ' +
              'Use web search to find real, currently-listed competing businesses before answering. '
            : 'You are a precise, honest business advisor. ') +
            'Respond with valid JSON only, no markdown fences, no preamble, ' +
            'no commentary about the search itself — just the JSON object.',
        },
        { role: 'user', content: buildPrompt(req.body, searchEnabled) },
      ],
      temperature: 0.4,
      max_completion_tokens: 4000,   // reasoning tokens count toward this
      reasoning_effort: 'low',       // keeps search + answer fast on a free tier
    };
    if (searchEnabled) {
      body.tools = [{ type: 'browser_search' }];
      body.tool_choice = 'auto';
    }
    return body;
  }

  // Pulls a JSON object out of the reply even if the model wrapped it in prose
  // or code fences, which search-enabled models do more often.
  function extractJson(raw) {
    if (!raw) throw new Error('empty response');
    try {
      return JSON.parse(raw);
    } catch {
      const fenced = raw.match(/```(?:json)?\s*([\s\S]*?)```/i);
      if (fenced) {
        try { return JSON.parse(fenced[1]); } catch { /* fall through */ }
      }
      const start = raw.indexOf('{');
      const end = raw.lastIndexOf('}');
      if (start !== -1 && end > start) {
        return JSON.parse(raw.slice(start, end + 1));
      }
      throw new Error('no JSON object found in response');
    }
  }

  // Search results can leave citation markers like 【3†L5-L9】 inside the text.
  function stripCitations(v) {
    if (typeof v === 'string') return v.replace(/【[^】]*】/g, '').replace(/\s{2,}/g, ' ').trim();
    if (Array.isArray(v)) return v.map(stripCitations);
    if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, stripCitations(x)]));
    return v;
  }

  async function callGroq(searchEnabled) {
    const body = buildRequest(searchEnabled);
    const byteSize = Buffer.byteLength(JSON.stringify(body), 'utf8');
    console.log(`Groq request (model=${activeModel}, search=${searchEnabled}): ${byteSize} bytes`);
    return axios.post(GROQ_URL, body, {
      headers: { 'Authorization': `Bearer ${GROQ_API_KEY}`, 'Content-Type': 'application/json' },
      // Worst case (search fails, then plain retry) stays under the website's 90 s limit.
      timeout: searchEnabled ? 45000 : 30000,
    });
  }

  // One call, but if Groq says the model itself is the problem, ask which models
  // this key can use, switch to a working one and repeat the call once.
  async function callHealing(searchEnabled) {
    try {
      return await callGroq(searchEnabled);
    } catch (e) {
      if (!isModelProblem(e)) throw e;
      let next = null;
      try { next = await pickWorkingModel(activeModel); } catch { /* listing failed: fall through */ }
      if (!next) throw e;
      console.warn(`Groq model "${activeModel}" unavailable (${e.response?.status}) — switching to "${next}"`);
      activeModel = next;
      return callGroq(searchEnabled);
    }
  }

  try {
    let response;
    let searchUsed = true;
    try {
      response = await callHealing(true);
    } catch (searchErr) {
      const status = searchErr.response?.status;
      // Any failure of the search-enabled call (tool rejected, too large, timeout,
      // overloaded) gets one honest retry without search. A retired model id
      // (404 / model_decommissioned) will fail again below and be logged clearly.
      console.warn(`Groq search call failed (${status || searchErr.code || searchErr.message}) — retrying without web search`);
      searchUsed = false;
      response = await callHealing(false);
    }

    const raw = response.data?.choices?.[0]?.message?.content;
    let parsed;
    try {
      parsed = stripCitations(extractJson(raw));
    } catch (parseErr) {
      console.error('Consultant JSON parse failed:', raw);
      return res.status(502).json({
        error: isSw
          ? 'Mshauri wa AI amerudisha muundo usiotarajiwa. Tafadhali jaribu tena.'
          : 'AI consultant returned an unexpected format. Please try again.'
      });
    }

    return res.status(200).json({
      ...parsed,
      search_used: searchUsed,
      generated_by: searchUsed
        ? (isSw
            ? 'Mshauri wa AI (pamoja na utafutaji wa mtandaoni kwa ushindani halisi — bado hakiki kabla ya kutegemea)'
            : 'AI consultant, with live web search for real competitors — cross-check specifics before relying on them')
        : (isSw
            ? 'Mshauri wa AI (utafutaji wa mtandaoni haukupatikana mara hii, kwa hiyo hakuna majina ya washindani yaliyotajwa)'
            : 'AI consultant (live web search was unavailable this time, so no specific competitors are named)'),
    });

  } catch (err) {
    if (err.response) {
      console.error(
        'Groq API error:', err.response.status, err.response.data,
        err.response.status === 404 || err.response.data?.error?.code === 'model_decommissioned'
          ? `(model "${activeModel}" is not available and no working model was found — open /api/consultant/status to see which models this key can use)`
          : ''
      );
      return res.status(502).json({
        error: isSw
          ? 'Huduma ya mshauri wa AI imerudisha hitilafu. Tafadhali jaribu tena.'
          : 'AI consultant service returned an error. Please try again.'
      });
    }
    console.error('Consultant route error:', err.message);
    return res.status(500).json({
      error: isSw
        ? 'Mshauri wa AI haupatikani kwa sasa.'
        : 'AI consultant is temporarily unavailable.'
    });
  }
});

module.exports = router;