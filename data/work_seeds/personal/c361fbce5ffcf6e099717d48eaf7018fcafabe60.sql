-- 课程作业下载登记，随对应文件一起提交。
START TRANSACTION;
DELETE FROM `work` WHERE `file_path` = 'personal/作业3(2412267_高家铭).zip';
INSERT INTO `work` (`title`, `type`, `file_path`, `description`, `create_time`) VALUES (
    '作业3(2412267_高家铭)',
    '个人',
    'personal/作业3(2412267_高家铭).zip',
    'WordPress开源建站',
    '2026-11-30 20:27:52'
);
COMMIT;
