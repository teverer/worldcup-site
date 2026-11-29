<?php
/**
 * Team: 国足世界杯夺冠队
 * Coding by 李佳婕 2413745, 20261129
 * 模块:部署文档 —— 根据实际启动端口生成本地前台地址配置
 */

$root = dirname(__DIR__);
$port = getenv('WC_FRONTEND_PORT');
if ($port === false || !preg_match('/^\d+$/D', $port) || (int) $port < 1 || (int) $port > 65535) {
    fwrite(STDERR, "Invalid WC_FRONTEND_PORT.\n");
    exit(2);
}

$target = $root . DIRECTORY_SEPARATOR . 'common' . DIRECTORY_SEPARATOR . 'config'
    . DIRECTORY_SEPARATOR . 'params-local.php';
$params = [];
if (is_file($target)) {
    try {
        $existing = require $target;
        if (is_array($existing)) {
            $params = $existing;
        }
    } catch (Throwable $exception) {
        fwrite(STDERR, "Unable to read common/config/params-local.php.\n");
        exit(3);
    }
}

$params['frontendUrl'] = 'http://localhost:' . (int) $port;
$content = "<?php\nreturn " . var_export($params, true) . ";\n";
$temporary = $target . '.tmp-' . bin2hex(random_bytes(4));

if (file_put_contents($temporary, $content, LOCK_EX) === false) {
    @unlink($temporary);
    fwrite(STDERR, "Unable to write common/config/params-local.php.\n");
    exit(3);
}
if (is_file($target) && !@unlink($target)) {
    @unlink($temporary);
    fwrite(STDERR, "Unable to replace common/config/params-local.php.\n");
    exit(3);
}
if (!@rename($temporary, $target)) {
    @unlink($temporary);
    fwrite(STDERR, "Unable to save common/config/params-local.php.\n");
    exit(3);
}

echo "Frontend URL configured: {$params['frontendUrl']}\n";
