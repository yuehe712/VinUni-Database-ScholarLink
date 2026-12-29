-- MySQL >= 8.0.18.
-- One statement fails closed on a name collision. Never reuse unrelated accounts.
CREATE USER 'scholarlink_owner'@'localhost' IDENTIFIED BY RANDOM PASSWORD,
    'scholarlink_applicant'@'localhost' IDENTIFIED BY RANDOM PASSWORD,
    'scholarlink_admin'@'localhost' IDENTIFIED BY RANDOM PASSWORD,
    'scholarlink_reporting'@'localhost' IDENTIFIED BY RANDOM PASSWORD,
    'scholarlink_auth'@'localhost' IDENTIFIED BY RANDOM PASSWORD,
    'scholarlink_worker'@'localhost' IDENTIFIED BY RANDOM PASSWORD;
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES,
      CREATE TEMPORARY TABLES, CREATE VIEW, SHOW VIEW, CREATE ROUTINE, ALTER ROUTINE, EXECUTE, TRIGGER
ON scholarlink.* TO 'scholarlink_owner'@'localhost';
