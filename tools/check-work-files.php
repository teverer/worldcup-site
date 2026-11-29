<?php
/**
 * Team: 国足世界杯夺冠队
 * Coding by 李佳婕 2413745, 20261129
 * 模块:框架与团队主页 —— 部署后校验作业记录与磁盘文件是否一致
 */

$root = dirname(__DIR__) . DIRECTORY_SEPARATOR . 'data';
$rootReal = realpath($root);
$useEnvironment = getenv('WC_DB_USE_ENV') === '1'
    || getenv('WC_DB_HOST') !== false
    || getenv('WC_DB_USER') !== false;

if ($useEnvironment) {
    $host = getenv('WC_DB_HOST') ?: 'localhost';
    $port = getenv('WC_DB_PORT') ?: '3306';
    $database = getenv('WC_DB_NAME') ?: 'worldcup';
    $username = getenv('WC_DB_USER') ?: 'root';
    $password = getenv('WC_DB_PASSWORD');
    $password = $password === false ? '' : $password;
} else {
    $configPath = dirname(__DIR__) . DIRECTORY_SEPARATOR . 'common' . DIRECTORY_SEPARATOR
        . 'config' . DIRECTORY_SEPARATOR . 'main-local.php';
    if (!is_file($configPath)) {
        fwrite(STDERR, "[ERROR] Database is not configured. Run deploy.bat auto first.\n");
        exit(2);
    }
    $config = require $configPath;
    $db = $config['components']['db'] ?? null;
    if (!is_array($db) || empty($db['dsn'])) {
        fwrite(STDERR, "[ERROR] common/config/main-local.php does not contain a database DSN.\n");
        exit(2);
    }
    $host = checkDsnValue($db['dsn'], 'host') ?: 'localhost';
    $port = checkDsnValue($db['dsn'], 'port') ?: '3306';
    $database = checkDsnValue($db['dsn'], 'dbname') ?: 'worldcup';
    $username = (string) ($db['username'] ?? 'root');
    $password = (string) ($db['password'] ?? '');
}

try {
    $pdo = new PDO(
        "mysql:host={$host};port={$port};dbname={$database};charset=utf8mb4",
        $username,
        $password,
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]
    );
    $rows = $pdo->query('SELECT `id`, `title`, `file_path` FROM `work` ORDER BY `id`')->fetchAll();
} catch (Throwable $exception) {
    fwrite(STDERR, "[ERROR] Unable to inspect work files: {$exception->getMessage()}\n");
    exit(2);
}

if ($rootReal === false) {
    fwrite(STDERR, "[ERROR] data directory does not exist.\n");
    exit(2);
}

$missing = [];
$knownPaths = [];
foreach ($rows as $row) {
    $relativePath = (string) $row['file_path'];
    if (!isValidWorkPath($relativePath)) {
        $missing[] = "{$relativePath} (invalid path)";
        continue;
    }

    $knownPaths[$relativePath] = true;
    $fullPath = realpath($root . DIRECTORY_SEPARATOR . $relativePath);
    if ($fullPath === false
        || !is_file($fullPath)
        || strpos($fullPath, $rootReal . DIRECTORY_SEPARATOR) !== 0) {
        $missing[] = "{$relativePath} (record #{$row['id']}: {$row['title']})";
    }
}

$orphanFiles = [];
foreach (['team', 'personal'] as $folder) {
    $directory = $root . DIRECTORY_SEPARATOR . $folder;
    if (!is_dir($directory)) {
        continue;
    }
    foreach (scandir($directory) ?: [] as $fileName) {
        if ($fileName === '.' || $fileName === '..' || $fileName === '.gitkeep') {
            continue;
        }
        $relativePath = $folder . '/' . $fileName;
        if (is_file($directory . DIRECTORY_SEPARATOR . $fileName) && !isset($knownPaths[$relativePath])) {
            $orphanFiles[] = $relativePath;
        }
    }
}

foreach ($orphanFiles as $relativePath) {
    fwrite(STDOUT, "[WARN] File has no work record: {$relativePath}\n");
}
if ($missing !== []) {
    foreach ($missing as $item) {
        fwrite(STDERR, "[ERROR] Missing work file: {$item}\n");
    }
    exit(1);
}

echo '[OK] Work records checked: ' . count($rows)
    . '; all referenced files exist'
    . ($orphanFiles === [] ? ".\n" : '; ' . count($orphanFiles) . " orphan file(s) warned.\n");

function isValidWorkPath($filePath)
{
    if (!is_string($filePath)
        || !preg_match('~^(team|personal)/([^/\\\\\x00-\x1F]+)$~uD', $filePath, $matches)) {
        return false;
    }

    $fileName = $matches[2];
    return $fileName !== '.'
        && $fileName !== '..'
        && $fileName[0] !== '.'
        && trim($fileName, " .") !== ''
        && !preg_match('~[<>:"|?*]|[. ]$~u', $fileName);
}

function checkDsnValue($dsn, $key)
{
    $body = preg_replace('~^mysql:~i', '', (string) $dsn);
    foreach (explode(';', $body) as $part) {
        $pair = explode('=', $part, 2);
        if (count($pair) === 2 && strcasecmp(trim($pair[0]), $key) === 0) {
            return trim($pair[1]);
        }
    }
    return null;
}
