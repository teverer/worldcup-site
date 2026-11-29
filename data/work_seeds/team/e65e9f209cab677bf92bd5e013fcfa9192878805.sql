-- 此文件由后台作业管理自动生成，请与对应作业文件一起提交。
START TRANSACTION;
DELETE FROM `work` WHERE `file_path` = 'team/国足世界杯夺冠队_实现文档(2411353_2411966_2412267_2413745).pdf';
INSERT INTO `work` (`title`, `type`, `file_path`, `description`, `create_time`) VALUES (
    '国足世界杯夺冠队_实现文档(2411353_2411966_2412267_2413745)',
    '团队',
    'team/国足世界杯夺冠队_实现文档(2411353_2411966_2412267_2413745).pdf',
    '团队作业3：实现文档',
    '2026-11-29 21:46:58'
);
COMMIT;
