-- 课程作业下载登记，随对应文件一起提交。
-- 2026-11-30：按课程命名要求，项目展示 PPT 改为「项目展示」，同时清理旧路径记录。
START TRANSACTION;
DELETE FROM `work` WHERE `file_path` = 'team/国足世界杯夺冠队_项目展示PPT(2411353_2411966_2412267_2413745).pptx';
DELETE FROM `work` WHERE `file_path` = 'team/国足世界杯夺冠队_项目展示(2411353_2411966_2412267_2413745).pptx';
INSERT INTO `work` (`title`, `type`, `file_path`, `description`, `create_time`) VALUES (
    '国足世界杯夺冠队_项目展示(2411353_2411966_2412267_2413745)',
    '团队',
    'team/国足世界杯夺冠队_项目展示(2411353_2411966_2412267_2413745).pptx',
    '团队作业6：项目展示PPT',
    '2026-11-30 15:08:28'
);
COMMIT;
