<?php
/**
 * Team: 国足世界杯夺冠队
 * Coding by 李佳婕 2413745, 20261129
 * 模块:部署文档 —— Windows 一键部署的数据库检查与导入后端
 *
 * 通过 PDO 连接 MySQL，不依赖 mysql.exe 的安装路径。
 */

$root = dirname(__DIR__);
$action = $argv[1] ?? 'status';
$allowReset = in_array('--reset', $argv, true);
$requiredTables = [
    'tournament',
    'team',
    'player',
    'user',
    'tournament_team',
    'squad',
    'game',
    'goal',
    'comment',
    'comment_like',
    'news',
    'team_info',
    'member',
    'work',
];

try {
    $settings = loadSettings($root);
    $server = connect($settings, false);
    $serverWarnings = [];
    $versionWarning = assertMysqlVersion($server);
    if ($versionWarning !== null) {
        $serverWarnings[] = $versionWarning;
    }

    if ($action === 'status') {
        $status = inspectDatabase($server, $settings, $requiredTables);
        respond(['ok' => true, 'warnings' => $serverWarnings] + $status);
    }

    if ($action === 'install') {
        $result = installDatabase($root, $server, $settings, $requiredTables, $allowReset);
        respond(['ok' => true, 'warnings' => $serverWarnings] + $result);
    }

    throw new RuntimeException("Unknown action: {$action}");
} catch (Throwable $exception) {
    respond([
        'ok' => false,
        'error' => $exception->getMessage(),
    ], 1);
}

function loadSettings($root)
{
    $useEnvironment = getenv('WC_DB_USE_ENV') === '1'
        || getenv('WC_DB_HOST') !== false
        || getenv('WC_DB_USER') !== false;

    if ($useEnvironment) {
        $settings = [
            'host' => getenv('WC_DB_HOST') ?: 'localhost',
            'port' => getenv('WC_DB_PORT') ?: '3306',
            'database' => getenv('WC_DB_NAME') ?: 'worldcup',
            'username' => getenv('WC_DB_USER') ?: 'root',
            'password' => getenv('WC_DB_PASSWORD'),
        ];
        $settings['password'] = $settings['password'] === false ? '' : $settings['password'];
        validateSettings($settings);
        return $settings;
    }

    $configPath = $root . DIRECTORY_SEPARATOR . 'common' . DIRECTORY_SEPARATOR . 'config'
        . DIRECTORY_SEPARATOR . 'main-local.php';
    if (!is_file($configPath)) {
        throw new RuntimeException('Database is not configured. Run deploy.bat auto first.');
    }

    $config = require $configPath;
    $db = $config['components']['db'] ?? null;
    if (!is_array($db) || empty($db['dsn'])) {
        throw new RuntimeException('common/config/main-local.php does not contain a database DSN.');
    }

    $dsn = (string) $db['dsn'];
    $settings = [
        'host' => dsnValue($dsn, 'host') ?: 'localhost',
        'port' => dsnValue($dsn, 'port') ?: '3306',
        'database' => dsnValue($dsn, 'dbname') ?: 'worldcup',
        'username' => (string) ($db['username'] ?? 'root'),
        'password' => (string) ($db['password'] ?? ''),
    ];
    validateSettings($settings);
    return $settings;
}

function dsnValue($dsn, $key)
{
    $body = preg_replace('~^mysql:~i', '', $dsn);
    foreach (explode(';', $body) as $part) {
        $pair = explode('=', $part, 2);
        if (count($pair) === 2 && strcasecmp(trim($pair[0]), $key) === 0) {
            return trim($pair[1]);
        }
    }
    return null;
}

function validateSettings(array $settings)
{
    if (!preg_match('/^[A-Za-z0-9_.:-]+$/D', $settings['host'])) {
        throw new RuntimeException('Invalid database host.');
    }
    if (!preg_match('/^\d+$/D', $settings['port'])
        || (int) $settings['port'] < 1
        || (int) $settings['port'] > 65535) {
        throw new RuntimeException('Invalid database port.');
    }
    if (!preg_match('/^[A-Za-z0-9_]+$/D', $settings['database'])) {
        throw new RuntimeException('Database name may only contain letters, numbers and underscores.');
    }
    if ($settings['username'] === '' || preg_match('/[\r\n]/', $settings['username'])) {
        throw new RuntimeException('Invalid database username.');
    }
}

function connect(array $settings, $includeDatabase)
{
    $dsn = "mysql:host={$settings['host']};port={$settings['port']};charset=utf8mb4";
    if ($includeDatabase) {
        $dsn = "mysql:host={$settings['host']};port={$settings['port']};dbname={$settings['database']};charset=utf8mb4";
    }

    return new PDO($dsn, $settings['username'], $settings['password'], [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        PDO::MYSQL_ATTR_MULTI_STATEMENTS => true,
    ]);
}

/**
 * 检查数据库版本。
 *
 * MySQL 8.0.16+ 和 MariaDB 10.4+（XAMPP 常见）都受支持；
 * 课程环境已在 MySQL 8.0.45 与 MariaDB 10.4.34 上跑通。
 *
 * @return string|null 需要提示用户的警告
 */
function assertMysqlVersion(PDO $server)
{
    $version = (string) $server->query('SELECT VERSION()')->fetchColumn();
    if (stripos($version, 'mariadb') !== false) {
        // 部分 MariaDB 会返回 5.5.5-10.4.x-MariaDB 的兼容前缀，取最后一个版本号。
        preg_match_all('/(\d+\.\d+\.\d+)/', $version, $matches);
        $mariadbVersion = $matches[1] !== [] ? end($matches[1]) : '';
        if ($mariadbVersion === '' || version_compare($mariadbVersion, '10.4.0', '<')) {
            throw new RuntimeException("MariaDB 10.4 or newer is required; server version: {$version}");
        }
        return null;
    }
    if (!preg_match('/^(\d+\.\d+\.\d+)/', $version, $matches)
        || version_compare($matches[1], '8.0.16', '<')) {
        throw new RuntimeException("MySQL 8.0.16 or newer is required; server version: {$version}");
    }
    return null;
}

function databaseExists(PDO $server, $database)
{
    $statement = $server->prepare(
        'SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = ?'
    );
    $statement->execute([$database]);
    return (int) $statement->fetchColumn() > 0;
}

function inspectDatabase(PDO $server, array $settings, array $requiredTables)
{
    $exists = databaseExists($server, $settings['database']);
    $tables = [];
    $workRecords = null;
    if ($exists) {
        $database = connect($settings, true);
        $tables = readTables($database);
        if (in_array('work', $tables, true)) {
            $workRecords = (int) $database->query('SELECT COUNT(*) FROM `work`')->fetchColumn();
        }
    }

    $missingTables = array_values(array_diff($requiredTables, $tables));
    return [
        'host' => $settings['host'],
        'port' => (int) $settings['port'],
        'database' => $settings['database'],
        'username' => $settings['username'],
        'databaseExists' => $exists,
        'schemaReady' => $missingTables === [],
        'tableCount' => count($tables),
        'missingTables' => $missingTables,
        'workRecords' => $workRecords,
        'serverVersion' => (string) $server->query('SELECT VERSION()')->fetchColumn(),
    ];
}

function installDatabase($root, PDO $server, array $settings, array $requiredTables, $allowReset)
{
    $exists = databaseExists($server, $settings['database']);
    $tables = [];
    if ($exists) {
        $database = connect($settings, true);
        $tables = readTables($database);
    }

    $missingTables = array_values(array_diff($requiredTables, $tables));
    if (!$allowReset && $tables !== [] && $missingTables !== []) {
        throw new RuntimeException(
            'Existing database has an incomplete schema. Run deploy.bat reset only after backing up your data.'
        );
    }

    $freshInstall = !$exists || $tables === [] || $allowReset;
    $quotedDatabase = '`' . $settings['database'] . '`';
    if (!$exists) {
        $server->exec(
            "CREATE DATABASE {$quotedDatabase} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
        );
    }

    $database = connect($settings, true);
    if ($freshInstall) {
        importSqlFile($root . '/data/install.sql', $database, $settings['database']);
        foreach ([
            'data/real_worldcup_data.sql',
            'data/real_worldcup_2026.sql',
            'data/module1_team_data.sql',
            'data/player_name_zh.sql',
            'data/real_worldcup_2026_extras.sql',
            'data/player_name_zh_2026.sql',
            'data/demo_news_comments.sql',
        ] as $relativePath) {
            importSqlFile($root . '/' . $relativePath, $database, $settings['database']);
        }
    }

    $seedCount = importWorkSeeds($root, $database, $settings['database']);
    $tables = readTables($database);
    $missingTables = array_values(array_diff($requiredTables, $tables));
    if ($missingTables !== []) {
        throw new RuntimeException('Schema is incomplete after deployment: ' . implode(', ', $missingTables));
    }

    return [
        'freshInstall' => $freshInstall,
        'tableCount' => count($tables),
        'workSeedFiles' => $seedCount,
        'workRecords' => (int) $database->query('SELECT COUNT(*) FROM `work`')->fetchColumn(),
    ];
}

function importWorkSeeds($root, PDO $database, $databaseName)
{
    $directory = $root . '/data/work_seeds';
    if (!is_dir($directory)) {
        return 0;
    }

    $files = [];
    $iterator = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($directory, FilesystemIterator::SKIP_DOTS)
    );
    foreach ($iterator as $file) {
        if ($file->isFile() && strtolower($file->getExtension()) === 'sql') {
            $files[] = $file->getPathname();
        }
    }
    sort($files, SORT_STRING);

    foreach ($files as $file) {
        importSqlFile($file, $database, $databaseName);
    }
    return count($files);
}

function importSqlFile($path, PDO $database, $databaseName)
{
    if (!is_file($path)) {
        throw new RuntimeException('Required SQL file is missing: ' . $path);
    }

    $sql = file_get_contents($path);
    if ($sql === false) {
        throw new RuntimeException('Unable to read SQL file: ' . $path);
    }
    if (strncmp($sql, "\xEF\xBB\xBF", 3) === 0) {
        $sql = substr($sql, 3);
    }

    $sql = preg_replace(
        '~CREATE\s+DATABASE\s+IF\s+NOT\s+EXISTS\s+`worldcup`~i',
        'CREATE DATABASE IF NOT EXISTS `' . $databaseName . '`',
        $sql
    );
    $sql = preg_replace(
        '~USE\s+`worldcup`\s*;~i',
        'USE `' . $databaseName . '`;',
        $sql
    );

    try {
        $database->exec($sql);
    } catch (Throwable $exception) {
        throw new RuntimeException(
            'Failed to import ' . basename($path) . ': ' . $exception->getMessage(),
            0,
            $exception
        );
    }
}

function readTables(PDO $database)
{
    $tables = $database->query('SHOW TABLES')->fetchAll(PDO::FETCH_COLUMN);
    sort($tables, SORT_STRING);
    return $tables;
}

function respond(array $payload, $exitCode = 0)
{
    // Keep the JSON ASCII-only. PowerShell 5.1 decodes native process output with
    // the console code page; raw UTF-8 Chinese can swallow the closing quote and
    // make the deployment script report "Unable to parse database helper output".
    echo json_encode($payload, JSON_UNESCAPED_SLASHES) . PHP_EOL;
    exit($exitCode);
}
