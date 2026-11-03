I'd like to experiment with `IAMDatabaseAuthenticationEnabled`.  Please create a cloudformation template that I can use as a lab.   create:

1. a minimal Aurora MySQL instance
2. an IAM role with admin access to the DB
3. A user that is assigned the role to access the DB
4. A minimal VPC with internal SGs only
5. Add a security group that allows access from the SG to the service port for the DB
6. A minimal EC2 instance with an EC2 profile that is assigned access to the DB using the role (or another, service role if needed); EC2 should be attached to the same SG
7. EC2 should have the arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore and allow SSM sesions to be created, removing the need for an SSH key
