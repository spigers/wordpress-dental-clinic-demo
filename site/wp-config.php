<?php
/**
 * WordPress base configuration for local Docker template.
 */

if (!function_exists('env_or_default')) {
	function env_or_default($key, $default) {
		$value = getenv($key);
		return ($value === false || $value === '') ? $default : $value;
	}
}

define('DB_NAME', env_or_default('WORDPRESS_DB_NAME', env_or_default('DB_NAME', 'wp')));
define('DB_USER', env_or_default('WORDPRESS_DB_USER', env_or_default('DB_USER', 'wp')));
define('DB_PASSWORD', env_or_default('WORDPRESS_DB_PASSWORD', env_or_default('DB_PASSWORD', 'changeme')));
define('DB_HOST', env_or_default('WORDPRESS_DB_HOST', env_or_default('DB_HOST', 'db:3306')));
define('DB_CHARSET', 'utf8mb4');
define('DB_COLLATE', '');

$table_prefix = env_or_default('WP_TABLE_PREFIX', 'wpyb_');

define('AUTH_KEY', env_or_default('WP_AUTH_KEY', 'local-template-auth-key-replace-me'));
define('SECURE_AUTH_KEY', env_or_default('WP_SECURE_AUTH_KEY', 'local-template-secure-auth-key-replace-me'));
define('LOGGED_IN_KEY', env_or_default('WP_LOGGED_IN_KEY', 'local-template-logged-in-key-replace-me'));
define('NONCE_KEY', env_or_default('WP_NONCE_KEY', 'local-template-nonce-key-replace-me'));
define('AUTH_SALT', env_or_default('WP_AUTH_SALT', 'local-template-auth-salt-replace-me'));
define('SECURE_AUTH_SALT', env_or_default('WP_SECURE_AUTH_SALT', 'local-template-secure-auth-salt-replace-me'));
define('LOGGED_IN_SALT', env_or_default('WP_LOGGED_IN_SALT', 'local-template-logged-in-salt-replace-me'));
define('NONCE_SALT', env_or_default('WP_NONCE_SALT', 'local-template-nonce-salt-replace-me'));

$site_url = env_or_default('WP_HOME', env_or_default('SITE_URL', 'http://example.test'));
define('WP_HOME', $site_url);
define('WP_SITEURL', env_or_default('WP_SITEURL', $site_url));

define('WP_DEBUG', filter_var(env_or_default('WP_DEBUG', 'false'), FILTER_VALIDATE_BOOLEAN));
define('WP_DEBUG_LOG', filter_var(env_or_default('WP_DEBUG_LOG', 'false'), FILTER_VALIDATE_BOOLEAN));
define('WP_DEBUG_DISPLAY', false);
define('FS_METHOD', 'direct');
define('DISALLOW_FILE_EDIT', true);

if (!defined('ABSPATH')) {
	define('ABSPATH', __DIR__ . '/');
}

require_once ABSPATH . 'wp-settings.php';
