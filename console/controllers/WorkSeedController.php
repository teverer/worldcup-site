<?php
/**
 * Team: 国足世界杯夺冠队
 * Coding by 李佳婕 2413745, 20261129
 * 模块:框架与团队主页 —— 已有作业记录批量导出命令
 */

namespace console\controllers;

use common\components\WorkSeedExporter;
use common\models\Work;
use yii\console\Controller;

class WorkSeedController extends Controller
{
    /**
     * 把数据库中已有的作业记录导出为 data/work_seeds 下的独立 SQL 文件。
     */
    public function actionExport()
    {
        $paths = WorkSeedExporter::exportAll(Work::getDb());
        $this->stdout('Exported ' . count($paths) . " work seed file(s).\n");
        foreach ($paths as $path) {
            $this->stdout(' - ' . $path . "\n");
        }
        return 0;
    }
}
