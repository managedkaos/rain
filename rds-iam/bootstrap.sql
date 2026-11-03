-- Run once as clusteradmin, using the generated Secrets Manager password.
CREATE USER 'iam_admin'@'%' IDENTIFIED WITH AWSAuthenticationPlugin AS 'RDS';
ALTER USER 'iam_admin'@'%' REQUIRE SSL;
GRANT rds_superuser_role TO 'iam_admin'@'%';
SET DEFAULT ROLE rds_superuser_role TO 'iam_admin'@'%';
SHOW GRANTS FOR 'iam_admin'@'%';
