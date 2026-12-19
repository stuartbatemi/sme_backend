// db.js — MySQL connection pool
// Works with local MySQL AND TiDB Cloud (MySQL-compatible, requires TLS).
// Set DB_SSL=true in the environment to turn TLS on (TiDB Cloud / any hosted DB).
// Leave it unset for local development.

const mysql = require('mysql2/promise');
require('dotenv').config();

const useSsl = String(process.env.DB_SSL || '').toLowerCase() === 'true';

const pool = mysql.createPool({
    host:               process.env.DB_HOST,
    port:               parseInt(process.env.DB_PORT) || 3306,
    user:               process.env.DB_USER,
    password:           process.env.DB_PASSWORD,
    database:           process.env.DB_NAME,
    waitForConnections: true,
    // Free-tier friendly: Render free = 512 MB RAM, TiDB Starter has
    // connection limits. 10 is plenty for a prototype.
    connectionLimit:    10,
    queueLimit:         0,
    timezone:           '+00:00',
    charset:            'utf8mb4',
    connectTimeout:     20000,   // serverless DBs can take a moment to wake
    enableKeepAlive:    true,
    keepAliveInitialDelay: 10000,
    ...(useSsl && { ssl: { minVersion: 'TLSv1.2', rejectUnauthorized: true } }),
});

// Test the connection on startup
pool.getConnection()
    .then(conn => {
        console.log(`✅ MySQL connected successfully${useSsl ? ' (TLS)' : ''}`);
        conn.release();
    })
    .catch(err => {
        console.error('❌ MySQL connection failed:', err.message);
        process.exit(1);  // stop the server if DB is unreachable
    });

module.exports = pool;
