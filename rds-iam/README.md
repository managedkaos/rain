# Aurora MySQL IAM authentication lab

This disposable lab creates one encrypted Aurora MySQL writer (`db.t4g.medium`), two private subnets in different AZs, and an Amazon Linux 2023 EC2 client. There is no internet gateway, NAT, public IP, SSH key, or inbound SSH rule. Aurora and EC2 share a security group whose only inbound rule allows TCP 3306 from itself. A separate endpoint SG allows HTTPS only from that shared SG. HTTPS egress is allowed, but routing limits it to private endpoints and regional S3.

The EC2 settings follow `../ec2/amazon-linux-2023.yml`: kernel 6.1 x86_64 AMI, configurable instance type (default `t3.medium`), 50 GiB gp3 root volume, Name tag, instance profile, and AmazonSSMManagedInstanceCore. The disk is also encrypted and IMDSv2 is required. This lab replaces the reference template's web server SG, Elastic IP, unrelated packages, and cfn-init/cfn-hup with private networking and a database-client bootstrap. Check `/var/log/user-data.log` if client installation fails; stack completion does not wait for package installation.

Two interface endpoints (`ssm`, `ssmmessages`) support current AL2023 SSM Agent sessions. A free S3 gateway endpoint supports AL2023 package downloads. Interface endpoints are deployed only in the EC2 AZ to reduce cost. Aurora still requires a subnet group spanning two AZs; there is only one DB instance and no reader failover target.

## Deploy

Use a sandbox account and a Region with at least two AZs, Aurora MySQL 3.10.6, and the selected instance classes. AWS CLI credentials need CloudFormation, networking, EC2, RDS, Secrets Manager, IAM creation and PassRole permissions. Session operators separately need `ssm:StartSession` for the client and required session document, plus resume/terminate permissions for their own sessions. The EC2 managed policy authorizes the agent; it does not authorize the human operator.

```bash
export AWS_DEFAULT_REGION=us-east-1
export STACK=aurora-iam-lab
aws cloudformation deploy --stack-name "$STACK" \
  --template-file template.yaml --capabilities CAPABILITY_IAM
aws cloudformation describe-stacks --stack-name "$STACK" \
  --query 'Stacks[0].Outputs' --output table
```

Override `EngineVersion`, `DBInstanceClass`, or `InstanceType` using `--parameter-overrides` if necessary. The engine version parameter is restricted to Aurora MySQL 3 because the parameter group and SQL target MySQL 8.0.

**Charges apply** for Aurora compute/storage, EC2/EBS, Secrets Manager, and the two interface endpoints. This is a small lab, not a free-tier deployment.

## Bootstrap the SQL administrator

IAM authorization and SQL privileges are separate. CloudFormation enables IAM authentication and creates IAM identities, but cannot natively create the MySQL account. Run `bootstrap.sql` once using the generated master password. The IAM login then receives Aurora's `rds_superuser_role` (Aurora-supported administrative privileges, not unrestricted MySQL SUPER).

1. On your workstation, download the public RDS certificate bundle:

   ```bash
   curl --fail --output global-bundle.pem \
     https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
   cat global-bundle.pem
   ```

2. Open the stack's `TerminalURL` or run its `StartSessionCommand`. In the EC2 session, paste that complete public certificate bundle into a file:

   ```bash
   cat > /tmp/global-bundle.pem <<'CERTIFICATES'
   # Replace this line with the complete PEM bundle from your workstation.
   CERTIFICATES
   source /etc/profile.d/iam-lab.sh
   command -v mysql
   ```

   The private client cannot download from the public truststore URL directly. The certificate bundle is public information; paste no credentials into this file. Wait for user data to finish if `mysql` is not yet installed.

3. As your workstation operator identity, retrieve the `MasterSecretArn` output from Secrets Manager's console and reveal its password. The EC2 role deliberately cannot read this secret. In the EC2 session, use the interactive password prompt:

   ```bash
   MYSQL_HISTFILE=/dev/null mysql --host="$DB_HOST" --port=3306 \
     --user=clusteradmin --password \
     --ssl-ca=/tmp/global-bundle.pem --ssl-verify-server-cert
   ```

4. Paste the contents of `bootstrap.sql` into MySQL, then `exit`. Keep this separate password-authenticated master account for recovery.

## Connect with the EC2 role

In the EC2 SSM session:

```bash
source /etc/profile.d/iam-lab.sh
TOKEN=$(aws rds generate-db-auth-token \
  --hostname "$DB_HOST" --port 3306 --username iam_admin)
MYSQL_PWD="$TOKEN" mysql --host="$DB_HOST" --port=3306 --user=iam_admin \
  --ssl-ca=/tmp/global-bundle.pem --ssl-verify-server-cert \
  --execute='SELECT CURRENT_USER(), CURRENT_ROLE(); SHOW DATABASES;'
unset TOKEN
```

The AL2023 MariaDB client supports the cleartext authentication plugin used inside TLS. If a different MySQL client is substituted, it may require `--enable-cleartext-plugin`. Tokens last 15 minutes for establishing a connection; generate a new one for retries. Token signing is local, so this path needs no RDS or STS VPC endpoint. The instance profile grants `rds-db:connect` only for this cluster's resource ID and `iam_admin`. Successful token generation alone does not verify permission; the SQL connection does.

## Exercise the IAM user and role

The template creates an IAM user with no password or access keys. Its only permission is to assume `DatabaseAdminRoleArn`; that role only permits connecting as `iam_admin`. IAM users assume roles rather than having a role directly attached. The EC2 service role grants the same connection permission independently, avoiding STS and extra endpoints.

To test the user path, an account administrator must provision an approved sign-in method for `LabUserName` outside this template. Configure a workstation CLI profile named `lab-user` for that identity, then add a role profile to your AWS config:

```ini
[profile lab-db-admin]
role_arn = REPLACE_WITH_DatabaseAdminRoleArn_OUTPUT
source_profile = lab-user
region = us-east-1
```

On the workstation, generate a token with the role (replace the endpoint):

```bash
aws rds generate-db-auth-token --profile lab-db-admin \
  --hostname REPLACE_WITH_DatabaseEndpoint_OUTPUT --port 3306 --username iam_admin
```

In the EC2 SSM session, use `read -rs TOKEN; echo`, paste that token and press Enter. Run the same `MYSQL_PWD="$TOKEN" mysql ...` command above and then `unset TOKEN`. Networking still traverses EC2, while the database authenticates the IAM user's assumed role. Do not export workstation AWS credentials onto EC2. This IAM user does not itself have SSM permissions; use the operator identity for the session.

For negative tests, generate a token with a different SQL username, or remove the connection permission through a template change and retry with a new token. Authentication should fail. In the RDS console/API the cluster reports `IAMDatabaseAuthenticationEnabled`; CloudFormation's property is `EnableIAMDatabaseAuthentication`.

## Cleanup

**The template explicitly deletes lab databases on stack deletion or replacement without a final snapshot. Use disposable data only.** Remove any sign-in credentials you added to the lab IAM user before deleting the stack; externally added IAM resources can prevent deletion.

```bash
aws cloudformation delete-stack --stack-name "$STACK"
aws cloudformation wait stack-delete-complete --stack-name "$STACK"
```

## Validation and references

`cfn-lint template.yaml` passes locally. This template has not been deployed or tested against a live account. Regional engine/instance availability, IAM authorization, SSM registration, and SQL authentication require deployment verification. CloudFormation Guard 3.2.1 passes the three focused rules in `lab.guard` (IAM authentication/encryption, private client settings, and database ingress), with zero violations. These lab-specific checks are not a comprehensive compliance audit. Run them with `cfn-guard validate --rules lab.guard --data template.yaml --output-format json`.

- [CloudFormation DBCluster properties](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-rds-dbcluster.html)
- [Create an IAM-authenticated SQL account](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/UsingWithRDS.IAMDBAuth.DBAccounts.html)
- [Aurora MySQL administrative role](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/AuroraMySQL.Compare-80-v3.html)
- [SSM private endpoints](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html)
