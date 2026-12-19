// restore_dump.js — load a mysqldump (.sql or .sql.gz) into the database in .env
//
//   node restore_dump.js path/to/sme_project_2026-12-17_020000.sql.gz
//
// Uses DB_HOST / DB_PORT / DB_USER / DB_PASSWORD / DB_NAME / DB_SSL from the
// environment (or .env). Point them at TiDB Cloud first. No mysql client needed.
// The dump is sent as ONE multi-statement query, so quoted semicolons inside
// data are handled by the server's own parser (no naive splitting).

require('dotenv').config();
const fs    = require('fs');
const zlib  = require('zlib');
const mysql = require('mysql2/promise');

(async () => {
    const file = process.argv[2];
    if (!file || !fs.existsSync(file)) {
        console.error('Usage: node restore_dump.js <dump.sql | dump.sql.gz>');
        process.exit(1);
    }

    let sql = fs.readFileSync(file);
    if (file.endsWith('.gz')) sql = zlib.gunzipSync(sql);
    sql = sql.toString('utf8');

    // Drop things a hosted DB may refuse: DEFINER clauses, CREATE DATABASE / USE.
    sql = sql
        .replace(/\/\*!\d+\s+DEFINER=[^*]*\*\//g, '')
        .replace(/^\s*CREATE DATABASE[^;]*;\s*$/gim, '')
        .replace(/^\s*USE\s+`?[\w-]+`?;\s*$/gim, '');

    const useSsl = String(process.env.DB_SSL || '').toLowerCase() === 'true';
    const conn = await mysql.createConnection({
        host:     process.env.DB_HOST,
        port:     parseInt(process.env.DB_PORT) || 3306,
        user:     process.env.DB_USER,
        password: process.env.DB_PASSWORD,
        database: process.env.DB_NAME,
        multipleStatements: true,
        charset:  'utf8mb4',
        connectTimeout: 30000,
        ...(useSsl && { ssl: { minVersion: 'TLSv1.2', rejectUnauthorized: true } }),
    });

    console.log(`Connected to ${process.env.DB_HOST}. Restoring ${file} (${(sql.length / 1024).toFixed(0)} KB)…`);
    await conn.query(sql);

    const [tables] = await conn.query('SHOW TABLES');
    console.log(`\nDone. ${tables.length} tables:`);
    for (const row of tables) {
        const name = Object.values(row)[0];
        const [[{ n }]] = await conn.query(`SELECT COUNT(*) AS n FROM \`${name}\``);
        console.log(`  ${name.padEnd(28)} ${n} rows`);
    }
    await conn.end();
})().catch(err => {
    console.error('Restore failed:', err.message);
    process.exit(1);
});
