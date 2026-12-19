// utils/jwt.js — JWT token helpers
const jwt = require('jsonwebtoken');
const crypto = require('crypto');
require('dotenv').config();
const { effectiveTier } = require('./access');

// Generate a short-lived access token (15 minutes)
// This is what React sends with every request to prove identity.
function generateAccessToken(userId, tier) {
    return jwt.sign(
        { userId, tier: effectiveTier(tier) },
        process.env.JWT_ACCESS_SECRET,
        { expiresIn: process.env.JWT_ACCESS_EXPIRES || '10m' }
    );
}

// Generate a long-lived refresh token (7 days)
// Used to get a new access token without logging in again.
// A random jwtid makes every token unique. Without it, two logins by the same
// user within the same second (e.g. register then an immediate auto-login)
// produce IDENTICAL tokens, and the UNIQUE token_hash column rejects the second
// one with "Duplicate entry" -> a 500 "Login failed" error.
function generateRefreshToken(userId) {
    return jwt.sign(
        { userId },
        process.env.JWT_REFRESH_SECRET,
        { expiresIn: process.env.JWT_REFRESH_EXPIRES || '7d', jwtid: crypto.randomUUID() }
    );
}

// Verify an access token — returns the payload or throws
function verifyAccessToken(token) {
    return jwt.verify(token, process.env.JWT_ACCESS_SECRET);
}

// Verify a refresh token — returns the payload or throws
function verifyRefreshToken(token) {
    return jwt.verify(token, process.env.JWT_REFRESH_SECRET);
}

module.exports = {
    generateAccessToken,
    generateRefreshToken,
    verifyAccessToken,
    verifyRefreshToken,
};
