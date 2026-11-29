<?php
/**
 * Team: 国足世界杯夺冠队
 * Coding by 李佳婕 2413745, 20261129
 * 模块:框架与团队主页 —— 作业记录种子自动生成与维护
 *
 * 每条作业记录生成一个独立 SQL 文件，避免多人上传时反复修改同一个文件。
 */

namespace common\components;

use common\models\Work;
use yii\db\Connection;
use yii\helpers\FileHelper;

class WorkSeedExporter
{
    /**
     * 导出全部已有作业记录，用于补齐功能上线前已经上传的数据。
     *
     * @return string[] 已写入的种子文件绝对路径
     */
    public static function exportAll(Connection $db)
    {
        $paths = [];
        $works = Work::find()->orderBy(['id' => SORT_ASC])->all();
        foreach ($works as $work) {
            $paths[] = self::export($work, $db);
        }
        return $paths;
    }

    /**
     * 写入或覆盖一条作业记录对应的种子文件。
     */
    public static function export(Work $work, Connection $db)
    {
        $path = self::seedPath($work->file_path);
        if ($path === null) {
            throw new \RuntimeException('作业文件路径不合法，无法生成数据库种子。');
        }

        self::writeFile($path, self::buildSql($work->getAttributes(), $db));
        return $path;
    }

    /**
     * 删除一条作业记录对应的种子文件。
     */
    public static function deleteForPath($filePath)
    {
        $path = self::seedPath($filePath);
        if ($path === null || !is_file($path)) {
            return true;
        }
        if (!@unlink($path)) {
            throw new \RuntimeException('无法删除作业种子文件：' . $path);
        }
        return true;
    }

    /**
     * 根据 data 下的相对路径得到稳定的种子文件路径。
     *
     * @return string|null
     */
    public static function seedPath($filePath)
    {
        if (!Work::isValidStoredPath($filePath)) {
            return null;
        }

        [$folder] = explode('/', $filePath, 2);
        return self::seedRoot() . DIRECTORY_SEPARATOR . $folder . DIRECTORY_SEPARATOR . sha1($filePath) . '.sql';
    }

    /**
     * 生成可重复执行的单条作业种子。
     */
    public static function buildSql(array $record, Connection $db)
    {
        $filePath = (string) ($record['file_path'] ?? '');
        if (self::seedPath($filePath) === null) {
            throw new \RuntimeException('作业文件路径不合法，无法生成 SQL。');
        }

        $createdAt = (string) ($record['create_time'] ?? '');
        if ($createdAt === '') {
            $createdAt = date('Y-m-d H:i:s');
        }

        $description = $record['description'] ?? null;
        $values = [
            'title' => $db->quoteValue((string) ($record['title'] ?? '')),
            'type' => $db->quoteValue((string) ($record['type'] ?? Work::TYPE_TEAM)),
            'file_path' => $db->quoteValue($filePath),
            'description' => $description === null || trim((string) $description) === ''
                ? 'NULL'
                : $db->quoteValue((string) $description),
            'create_time' => $db->quoteValue($createdAt),
        ];

        return "-- 此文件由后台作业管理自动生成，请与对应作业文件一起提交。\n"
            . "START TRANSACTION;\n"
            . "DELETE FROM `work` WHERE `file_path` = {$values['file_path']};\n"
            . "INSERT INTO `work` (`title`, `type`, `file_path`, `description`, `create_time`) VALUES (\n"
            . "    {$values['title']},\n"
            . "    {$values['type']},\n"
            . "    {$values['file_path']},\n"
            . "    {$values['description']},\n"
            . "    {$values['create_time']}\n"
            . ");\n"
            . "COMMIT;\n";
    }

    private static function seedRoot()
    {
        return Work::storageRoot() . DIRECTORY_SEPARATOR . 'work_seeds';
    }

    private static function writeFile($path, $content)
    {
        $directory = dirname($path);
        FileHelper::createDirectory($directory, 0775, true);
        $temporary = $path . '.tmp-' . bin2hex(random_bytes(4));

        if (file_put_contents($temporary, $content, LOCK_EX) === false) {
            @unlink($temporary);
            throw new \RuntimeException('无法写入作业种子临时文件：' . $temporary);
        }
        if (is_file($path) && !@unlink($path)) {
            @unlink($temporary);
            throw new \RuntimeException('无法替换旧作业种子文件：' . $path);
        }
        if (!@rename($temporary, $path)) {
            @unlink($temporary);
            throw new \RuntimeException('无法保存作业种子文件：' . $path);
        }
    }
}
