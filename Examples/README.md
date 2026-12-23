# Example sites

One small folder per thing the app can run. Each page prints `<folder name>: ok` and what it reached, or says which service to start. They are test sites, not templates: no design, no extra features. This folder holds the sources; the sites run from copies in the projects folder (`~/Sites`), beside the owner's other projects.

| Folder | Address | What it shows |
|---|---|---|
| `example_static_html` | `https://example-static-html.local` | Plain files from Apache over HTTPS |
| `example_php_hello` | `https://example-php-hello.local` | PHP 8.5 |
| `example_php84_hello` | `https://example-php84-hello.local` | PHP 8.4 beside 8.5 |
| `example_php_mysql84` | `https://example-php-mysql84.local` | PHP and MySQL 8.4, port 3306 |
| `example_php_mysql80` | `https://example-php-mysql80.local` | PHP and MySQL 8.0, port 3308 |
| `example_php_mysql97` | `https://example-php-mysql97.local` | PHP and MySQL 9.7, port 3309 |
| `example_php_mariadb` | `https://example-php-mariadb.local` | PHP and MariaDB 11.8, port 3307 |
| `example_php_postgresql` | `https://example-php-postgresql.local` | PHP and PostgreSQL 19, port 5432 |
| `example_php_sqlite` | `https://example-php-sqlite.local` | PHP and an SQLite file; public folder `public` |
| `example_php_valkey` | `https://example-php-valkey.local` | PHP and Valkey 9, port 6379, database 15 |
| `example_php_redis` | `https://example-php-redis.local` | PHP and Redis 8, port 6380, database 15 |
| `example_php_memcached` | `https://example-php-memcached.local` | PHP and Memcached 1.6, port 11211, through the memcached extension |
| `example_php_mail` | `https://example-php-mail.local` | PHP's `mail()`, caught by Mailpit: `https://mailpit.local` |
| `example_php_composer` | `https://example-php-composer.local` | A class loaded through Composer's autoloader |
| `example_node_build` | `https://example-node-build.local` | A build made with Node.js and npm, served as files |
| `example_python_flask` | `https://example-python-flask.local` | Flask on Python 3.15, in the folder's own `.venv`, as an app with its own server |
| `example_ruby_sinatra` | `https://example-ruby-sinatra.local` | Sinatra and Puma on Ruby 4.0, gems in `vendor/bundle`, as an app with its own server |
| `example_elixir_mix` | `https://example-elixir-mix.local` | A Mix project without packages on Elixir 1.20 and Erlang 29, as an app with its own server |
| `example_php_htaccess` | `https://example-php-htaccess.local`, `https://example-other-name.local` | `.htaccess` rewriting, a second name, PHP 8.4 |
| `example_laravel` (only in the projects folder, not in git) | `https://example-laravel.local` | Laravel's own starter project: MySQL 8.4, Redis 8, Mailpit, a Vite build |

## Setting them up

1. `scripts/install-examples <projects folder> <the app's commands folder>` copies every folder here into the projects folder and writes there: `vendor/` for the Composer example, `built.txt` for the Node.js one, `.venv/` with Flask for the Python one, `vendor/bundle/` with Sinatra and Puma for the Ruby one and `_build/` for the Elixir one. An example whose language is not installed is skipped.
2. In the app: Add Service for each program a page names; New Site for each copied folder (public folder `public` where the folder has one).
3. Each database example: New Database with the folder's name on that server's page, then Import Dump with the folder's `database.sql`.
4. Laravel: `composer create-project laravel/laravel example_laravel` in the projects folder, set the database, cache and mail lines of its `.env`, `php artisan migrate`, `npm install`, `npm run build`.

The database pages sign in as `root` or `postgres` without a password, which the app's servers accept from this Mac only.
