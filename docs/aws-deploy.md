# Deploying to AWS (EC2)

This runs the same Docker Compose stack on one EC2 instance: Oracle Database Free and the
Flask API in containers, served on port 80. Setup takes about 10 minutes, most of it waiting.

## Cost

New AWS accounts get free-tier credits. Pick an instance type marked **Free tier eligible**
in the launch wizard with at least 2 GB of memory, such as `t3.small`. Oracle Database Free
needs roughly 2 GB, and the user-data script adds 2 GB of swap as headroom.
Set a billing alarm (Billing > Budgets) before you start, and stop or terminate the instance
when you no longer need it.

## 1. Launch the instance

1. EC2 console > **Launch instance**.
2. Name: `transit-fare-api`. AMI: **Amazon Linux 2023** (x86_64).
3. Instance type: `t3.small` (or another free-tier eligible type with 2 GB+ memory).
4. Key pair: create one so you can SSH in later.
5. Network settings > security group, allow:
   - **SSH (22)** from *My IP* only
   - **HTTP (80)** from *Anywhere* (or only your IP while testing)
   Do not open port 1521; the database is only reachable inside the instance.
6. Storage: 20 GB gp3.
7. Advanced details > **User data**: paste the contents of [`deploy/aws/user-data.sh`](../deploy/aws/user-data.sh).
8. Launch.

## 2. Check it

Give it 5 to 10 minutes, then open `http://<public IPv4 address>` in a browser.
From your own machine you can also run:

```bash
./scripts/smoke_test.sh http://<public IPv4 address>
```

If the page does not load, SSH in and look at the setup log:

```bash
ssh -i your-key.pem ec2-user@<public IP>
sudo tail -50 /var/log/fare-setup.log
cd /opt/transit-fare-api && docker compose ps && docker compose logs --tail 50 api
```

## 3. Day-to-day operations

| Task | Command (on the instance, in `/opt/transit-fare-api`) |
| --- | --- |
| Deploy new code | `git pull && docker compose up -d --build` |
| Back up now | `./scripts/backup.sh` (also runs nightly from cron at 07:00 UTC) |
| Restore | `./scripts/restore.sh backups/fares_<timestamp>.dmp.gz` |
| Logs | `docker compose logs -f api` |
| Stop / start | `docker compose stop` / `docker compose start` |

Copy backups off the instance for safety, for example to S3:

```bash
aws s3 cp backups/ s3://<your-bucket>/fare-backups/ --recursive --exclude "*" --include "*.gz"
```

## 4. Clean up

EC2 > Instances > select it > **Instance state > Terminate**. This deletes the disk too, so
download any backups you want first.
