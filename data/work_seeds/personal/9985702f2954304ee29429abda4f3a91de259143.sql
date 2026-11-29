-- 此文件由后台作业管理自动生成，请与对应作业文件一起提交。
START TRANSACTION;
DELETE FROM `work` WHERE `file_path` = 'personal/作业2(2413745_李佳婕).zip';
INSERT INTO `work` (`title`, `type`, `file_path`, `description`, `create_time`) VALUES (
    '作业2(2413745_李佳婕)',
    '个人',
    'personal/作业2(2413745_李佳婕).zip',
    NULL,
    '2026-11-29 17:53:05'
);
COMMIT;
