#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

if [[ ! -f .env ]]; then
  echo "Missing .env. Run: cp .env.example .env"
  exit 1
fi

set -a
source .env
set +a

SITE_URL="${SITE_URL:-http://localhost:8082}"
DEMO_USER="demo_admin"
DEMO_EMAIL="demo@example.test"
DEMO_PASS="demo_admin"
TABLE_PREFIX="${WP_TABLE_PREFIX:-wpyb_}"
APP_SECRET_KEY="${APP_SECRET_KEY:-}"

run_wp() {
  docker compose run --rm wpcli "$@"
}

echo "Waiting for database..."
until docker compose exec -T db sh -lc 'mysqladmin ping -uroot -p"$MYSQL_ROOT_PASSWORD" --silent' >/dev/null 2>&1; do
  sleep 2
done

echo "Waiting for WordPress..."
until run_wp core is-installed >/dev/null 2>&1; do
  sleep 2
done

echo "Applying site URL: ${SITE_URL}"
run_wp option update home "$SITE_URL"
run_wp option update siteurl "$SITE_URL"

for placeholder in "http://example.test" "__SITE_URL__" "http://localhost:8082"; do
  if [[ "$placeholder" != "$SITE_URL" ]]; then
    run_wp search-replace "$placeholder" "$SITE_URL" --all-tables --precise --skip-columns=guid --quiet || true
  fi
done

# Normalize accidental "/htdocs" URL variants from older local snapshots.
run_wp search-replace "${SITE_URL}/htdocs" "$SITE_URL" --all-tables --precise --skip-columns=guid --quiet || true
run_wp search-replace "http://example.test/htdocs" "$SITE_URL" --all-tables --precise --skip-columns=guid --quiet || true
run_wp search-replace "http://localhost:8082/htdocs" "$SITE_URL" --all-tables --precise --skip-columns=guid --quiet || true

echo "Enforcing demo admin user"
if ! run_wp user get "$DEMO_USER" --field=ID >/dev/null 2>&1; then
  run_wp user create "$DEMO_USER" "$DEMO_EMAIL" --role=administrator --user_pass="$DEMO_PASS"
fi

DEMO_ID="$(run_wp user get "$DEMO_USER" --field=ID)"
run_wp user update "$DEMO_ID" --user_email="$DEMO_EMAIL" --role=administrator --user_pass="$DEMO_PASS"

mapfile -t OTHER_USER_IDS < <(run_wp user list --field=ID | grep -v "^${DEMO_ID}$" || true)
if [[ "${#OTHER_USER_IDS[@]}" -gt 0 ]]; then
  run_wp user delete "${OTHER_USER_IDS[@]}" --reassign="$DEMO_ID" --yes
fi

run_wp db query "DELETE FROM ${TABLE_PREFIX}usermeta WHERE user_id NOT IN (${DEMO_ID});"
run_wp option update admin_email "$DEMO_EMAIL"
run_wp search-replace "demo-admin@example.test" "$DEMO_EMAIL" --all-tables --precise --skip-columns=guid --quiet || true

# Clear common sensitive option values while keeping plugin/theme config structure.
run_wp db query "UPDATE ${TABLE_PREFIX}options SET option_value='' WHERE option_name IN ('mailserver_login','mailserver_pass','mailserver_url','elementor_google_maps_api_key','elementor_connect_site_key','secret_key');"
run_wp db query "UPDATE ${TABLE_PREFIX}options SET option_value='demo@example.test' WHERE option_name='admin_email';"
run_wp db query "DELETE FROM ${TABLE_PREFIX}options WHERE option_name IN ('elementor_remote_info_feed_data','_elementor_home_screen_data','_elementor_free_to_pro_upsell','_elementor_notifications_data','_elementor_v4_promotions','_hello-elementor_notifications');"

# Remove volatile cache/transient rows and editor leftovers from the seed source DB.
run_wp transient delete --all >/dev/null 2>&1 || true
run_wp db query "DELETE FROM ${TABLE_PREFIX}options WHERE option_name LIKE '_transient_timeout_%' OR option_name LIKE '_site_transient_timeout_%';"
run_wp db query "DELETE FROM ${TABLE_PREFIX}posts WHERE post_type='revision' OR post_status IN ('auto-draft','trash') OR post_type='customize_changeset';"
run_wp db query "DELETE pm FROM ${TABLE_PREFIX}postmeta pm LEFT JOIN ${TABLE_PREFIX}posts p ON p.ID = pm.post_id WHERE p.ID IS NULL;"

if [[ -n "$APP_SECRET_KEY" ]]; then
  run_wp option update secret_key "$APP_SECRET_KEY"
else
  echo "Note: APP_SECRET_KEY is not set in .env; secret_key remains blank in DB."
fi

REGISTER_MEDIA_PHP="$(cat <<'PHP'
require_once ABSPATH . 'wp-admin/includes/image.php';

global $wpdb;
$upload = wp_upload_dir();
$basedir = trailingslashit($upload['basedir']);
$baseurl = trailingslashit($upload['baseurl']);

$path_sources = [];
$attachment_ids = [];
$seen_paths = [];
$created_ids = [];

$extract_paths = static function ($text, $source) use (&$path_sources, &$seen_paths) {
    if (!is_string($text) || $text === '') {
        return;
    }
    if (!preg_match_all('~(?:https?:)?//[^\s"\')]+/wp-content/uploads/[^\s"\')]+|/wp-content/uploads/[^\s"\')]+~i', $text, $matches)) {
        return;
    }
    foreach ($matches[0] as $raw) {
        $raw = html_entity_decode($raw, ENT_QUOTES);
        $raw = strtok($raw, '?#');
        $path = parse_url($raw, PHP_URL_PATH);
        if (!$path) {
            $path = $raw;
        }
        $needle = '/wp-content/uploads/';
        $pos = stripos($path, $needle);
        if ($pos === false) {
            continue;
        }
        $rel = ltrim(substr($path, $pos + strlen($needle)), '/');
        $rel = urldecode($rel);
        if ($rel === '' || isset($seen_paths[$rel])) {
            continue;
        }
        $seen_paths[$rel] = true;
        $path_sources[$rel][] = $source;
    }
};

$find_attachment_by_relative = static function ($rel) use ($wpdb, $baseurl) {
    $id = (int) $wpdb->get_var($wpdb->prepare(
        "SELECT post_id FROM {$wpdb->postmeta} WHERE meta_key = '_wp_attached_file' AND meta_value = %s LIMIT 1",
        $rel
    ));
    if ($id > 0) {
        return $id;
    }

    $url = $baseurl . ltrim($rel, '/');
    $id = attachment_url_to_postid($url);
    if ($id > 0) {
        return (int) $id;
    }

    $dirname = dirname($rel);
    if ($dirname === '.') {
        $dirname = '';
    }
    $basename = wp_basename($rel);
    $candidates = [];

    $candidates[] = preg_replace('/-scaled(?=\.[^.]+$)/', '', $basename);
    $candidates[] = preg_replace('/-\d+x\d+(?=\.[^.]+$)/', '', $basename);
    $candidates[] = preg_replace('/@2x(?=\.[^.]+$)/', '', $basename);

    foreach (array_unique($candidates) as $candidate) {
        if (!is_string($candidate) || $candidate === '' || $candidate === $basename) {
            continue;
        }
        $candidate_rel = ($dirname !== '' ? $dirname . '/' : '') . $candidate;
        $id = (int) $wpdb->get_var($wpdb->prepare(
            "SELECT post_id FROM {$wpdb->postmeta} WHERE meta_key = '_wp_attached_file' AND meta_value = %s LIMIT 1",
            $candidate_rel
        ));
        if ($id > 0) {
            return $id;
        }
    }

    return 0;
};

$rows = $wpdb->get_results("SELECT ID, post_type, post_content FROM {$wpdb->posts} WHERE post_content LIKE '%/wp-content/uploads/%'");
foreach ($rows as $row) {
    $extract_paths($row->post_content, "post:{$row->ID}:{$row->post_type}");
}

$meta_rows = $wpdb->get_results("SELECT post_id, meta_key, meta_value FROM {$wpdb->postmeta} WHERE meta_value LIKE '%/wp-content/uploads/%'");
foreach ($meta_rows as $row) {
    $extract_paths($row->meta_value, "postmeta:{$row->post_id}:{$row->meta_key}");
}

$opt_rows = $wpdb->get_results("SELECT option_name, option_value FROM {$wpdb->options} WHERE option_value LIKE '%/wp-content/uploads/%'");
foreach ($opt_rows as $row) {
    $extract_paths($row->option_value, "option:{$row->option_name}");
}

$explicit_option_ids = [
    (int) get_option('site_icon'),
    (int) get_theme_mod('custom_logo'),
];
$mods = get_option('theme_mods_astra');
if (is_array($mods)) {
    foreach (['custom_logo', 'mobile_header_logo', 'retina_logo', 'transparent_header_logo'] as $k) {
        if (!empty($mods[$k]) && is_numeric($mods[$k])) {
            $explicit_option_ids[] = (int) $mods[$k];
        }
    }
}

foreach (array_unique($explicit_option_ids) as $id) {
    if ($id > 0 && get_post_type($id) === 'attachment') {
        $attachment_ids[$id] = true;
    }
}

foreach (array_keys($seen_paths) as $rel) {
    $id = $find_attachment_by_relative($rel);
    if ($id > 0) {
        $attachment_ids[$id] = true;
        continue;
    }

    $abs = $basedir . $rel;
    if (!is_file($abs)) {
        continue;
    }

    $filetype = wp_check_filetype($abs);
    if (empty($filetype['type']) || strpos((string) $filetype['type'], 'image/') !== 0) {
        continue;
    }

    $title = preg_replace('/[-_]+/', ' ', pathinfo($rel, PATHINFO_FILENAME));
    $attachment = [
        'post_mime_type' => $filetype['type'],
        'post_title' => ucwords(trim((string) $title)),
        'post_status' => 'inherit',
    ];

    $attach_id = wp_insert_attachment($attachment, $abs, 0, true);
    if (is_wp_error($attach_id) || !$attach_id) {
        continue;
    }

    update_post_meta($attach_id, '_wp_attached_file', $rel);
    if (is_writable(dirname($abs))) {
        $meta = wp_generate_attachment_metadata($attach_id, $abs);
        if (!is_wp_error($meta) && is_array($meta)) {
            wp_update_attachment_metadata($attach_id, $meta);
        }
    }

    $attachment_ids[(int) $attach_id] = true;
    $created_ids[] = (int) $attach_id;
}

foreach (array_keys($attachment_ids) as $id) {
    $file = get_attached_file($id);
    if (!$file || !is_file($file)) {
        continue;
    }
    $meta = wp_get_attachment_metadata($id);
    if ((!is_array($meta) || empty($meta['sizes'])) && is_writable(dirname($file))) {
        $new_meta = wp_generate_attachment_metadata($id, $file);
        if (!is_wp_error($new_meta) && is_array($new_meta)) {
            wp_update_attachment_metadata($id, $new_meta);
        }
    }
}

ksort($attachment_ids);
$keep_count = count($attachment_ids);
$created_count = count($created_ids);

WP_CLI::line('Used upload paths discovered: ' . count($seen_paths));
WP_CLI::line('Attachment IDs in keep set: ' . $keep_count);
WP_CLI::line('Attachments registered during setup: ' . $created_count);
if ($created_count > 0) {
    WP_CLI::line('Registered IDs: ' . implode(', ', $created_ids));
}
PHP
)"

run_wp eval "$REGISTER_MEDIA_PHP"

# Final scrub to keep seed lean and remove external feed payloads.
run_wp transient delete --all >/dev/null 2>&1 || true
run_wp db query "DELETE FROM ${TABLE_PREFIX}options WHERE option_name LIKE '_transient_%' OR option_name LIKE '_site_transient_%';"

echo "Setup completed"
echo "Site URL: ${SITE_URL}"
echo "WP Admin user: ${DEMO_USER}"
echo "WP Admin password: ${DEMO_PASS}"
