// setup_db.js — build the whole Fursa database from scratch.
//
//   node setup_db.js
//
// Reads DB_HOST / DB_PORT / DB_USER / DB_PASSWORD / DB_NAME / DB_SSL from the
// environment (or .env) and runs fursa_full_setup.sql against it, then prints
// every table with its row count.
//
// Run it ONCE, on an empty database. If the "users" table already exists it
// stops and changes nothing (the setup adds columns and seed rows, which
// cannot safely be repeated).
//
//   node setup_db.js --reset
//
// DELETES Fursa's own tables (and the data in them) and rebuilds them. Use it
// only on a new/empty database, or to recover from a half-finished setup.
// It never touches any other table in the database.

require('dotenv').config();
const fs    = require('fs');
const path  = require('path');
const mysql = require('mysql2/promise');

const EXPECTED = [
    'advisory_sessions', 'audit_log', 'login_events', 'microfinance_institutions',
    'password_resets', 'payments', 'recommendation_events', 'refresh_tokens', 'street_insights', 'users',
];

(async () => {
    for (const k of ['DB_HOST', 'DB_USER', 'DB_PASSWORD', 'DB_NAME']) {
        if (!process.env[k]) { console.error(`Missing ${k} — set it in .env first.`); process.exit(1); }
    }
    const file = path.join(__dirname, 'fursa_full_setup.sql');
    const sql  = fs.readFileSync(file, 'utf8');
    const useSsl = String(process.env.DB_SSL || '').toLowerCase() === 'true';

    const conn = await mysql.createConnection({
        host: process.env.DB_HOST,
        port: parseInt(process.env.DB_PORT) || 3306,
        user: process.env.DB_USER,
        password: process.env.DB_PASSWORD,
        database: process.env.DB_NAME,
        multipleStatements: true,
        charset: 'utf8mb4',
        connectTimeout: 30000,
        ...(useSsl && { ssl: { minVersion: 'TLSv1.2', rejectUnauthorized: true } }),
    });

    console.log(`Connected to ${process.env.DB_HOST}:${process.env.DB_PORT || 3306}${useSsl ? ' (TLS)' : ''}, database "${process.env.DB_NAME}".`);
    if (process.argv.includes('--reset')) {
        console.log(`--reset: dropping Fursa tables (ONLY these ${EXPECTED.length} names)…`);
        await conn.query('SET FOREIGN_KEY_CHECKS = 0');
        for (const t of EXPECTED) await conn.query(`DROP TABLE IF EXISTS \`${t}\``);
        await conn.query('SET FOREIGN_KEY_CHECKS = 1');
    }
    const [existing] = await conn.query("SHOW TABLES LIKE 'users'");
    if (existing.length) {
        console.error('\nThis database already has Fursa tables. Nothing was changed.');
        console.error('Setup is meant to run once on an EMPTY database.');
        console.error('If this is a new database or a half-finished setup, run:  node setup_db.js --reset');
        await conn.end();
        process.exit(3);
    }
    console.log('Building tables…');
    await conn.query(sql);

    const [rows] = await conn.query('SHOW TABLES');
    const have = rows.map(r => Object.values(r)[0]);
    console.log(`\n${have.length} tables:`);
    for (const t of have.sort()) {
        const [[{ n }]] = await conn.query(`SELECT COUNT(*) AS n FROM \`${t}\``);
        console.log(`  ${t.padEnd(28)} ${n} rows`);
    }
    const missing = EXPECTED.filter(t => !have.includes(t));
    await conn.end();
    if (missing.length) { console.error(`\nMISSING TABLES: ${missing.join(', ')}`); process.exit(2); }
    console.log('\n' + `All ${EXPECTED.length} expected tables present. Database is ready.`);
})().catch(err => { console.error('Setup failed:', err.message); process.exit(1); });
