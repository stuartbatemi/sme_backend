// utils/access.js
// ─────────────────────────────────────────────────────────────────
// Central switches for "Fursa is free" mode.
//
//   FREE_ACCESS_MODE      (default: ON)  — set to 'false' to bring the
//                         paid Regular/Premium split back. While ON,
//                         every user and every guest gets the full
//                         (formerly Premium) experience.
//   REGULAR_MODEL_ENABLED (default: OFF) — the original `sme_model`
//                         service is ON HOLD until a stronger model
//                         replaces it. Set to 'true' only if you
//                         redeploy it and want Regular users routed to it.
//
// The `users.tier` column is deliberately left untouched in the DB so
// nothing is lost: when paid tiers return, flip FREE_ACCESS_MODE=false.
// ─────────────────────────────────────────────────────────────────
require('dotenv').config();

function isFreeAccess() {
    return process.env.FREE_ACCESS_MODE !== 'false';
}

function isRegularModelEnabled() {
    return process.env.REGULAR_MODEL_ENABLED === 'true';
}

// The tier the app should ACT on, regardless of what is stored.
function effectiveTier(storedTier) {
    if (isFreeAccess()) return 'premium';
    return storedTier === 'premium' ? 'premium' : 'regular';
}

// Railway/Render often hand out bare hostnames; axios needs a scheme.
function withScheme(url) {
    if (!url) return url;
    return /^https?:\/\//i.test(url) ? url : `https://${url}`;
}

module.exports = { isFreeAccess, isRegularModelEnabled, effectiveTier, withScheme };
