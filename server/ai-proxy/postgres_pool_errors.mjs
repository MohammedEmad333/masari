// Without listeners, a dropped PostgreSQL connection emits an unhandled
// 'error' event that terminates the process. The pool discards the broken
// client itself; the next query opens a new connection.
export function handlePoolErrors(pool, { log = line => process.stderr.write(line) } = {}) {
  // Idle clients: already reported by the client listener below.
  pool.on('error', () => {});
  // The pool stops listening while a client is checked out for a transaction,
  // so every client also needs its own listener.
  pool.on('connect', client => {
    let reported = false;
    client.on('error', error => {
      if (reported) return;
      reported = true;
      // Only a well-formed code is logged, never messages or connection details.
      const code = /^[A-Z0-9_]{1,40}$/.test(error?.code ?? '') ? error.code : 'unknown';
      log(JSON.stringify({ event: 'postgres_connection_lost', code }) + '\n');
    });
  });
  return pool;
}
