# AWS ECS Commerce Demo - Architecture & Deployment Overview

## Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────────────────────┐
│                              INTERNET / USERS                                   │
└───────────────────────────────────────────────────────────────────────────────┬─┘
                                      │
                                      ↓
                     ┌────────────────────────────────┐
                     │   AWS Route 53 (DNS)           │
                     │   (Optional - Custom Domain)   │
                     └────────────────┬────────────────┘
                                      │
                                      ↓
                     ┌────────────────────────────────┐
                     │   AWS CloudFront / WAF          │
                     │   (Optional - Security)        │
                     └────────────────┬────────────────┘
                                      │
                                      ↓
        ┌─────────────────────────────────────────────────────────┐
        │                    AWS VPC (10.40.0.0/16)               │
        │                                                         │
        │  ┌──────────────────────────────────────────────────┐  │
        │  │          PUBLIC SUBNETS (AZ1 & AZ2)             │  │
        │  │   - NAT Gateway for private subnet egress       │  │
        │  │                                                  │  │
        │  │  ┌──────────────────────────────────────────┐   │  │
        │  │  │  Application Load Balancer (ALB)        │   │  │
        │  │  │  - Distributes traffic across services  │   │  │
        │  │  │  - Health checks on port 80/443         │   │  │
        │  │  └────────────┬─────────────────────────────┘   │  │
        │  └───────────────┼──────────────────────────────────┘  │
        │                  │                                     │
        │  ┌───────────────┼──────────────────────────────────┐  │
        │  │               ↓                                  │  │
        │  │  PRIVATE SUBNETS (AZ1 & AZ2)                  │  │
        │  │                                                  │  │
        │  │  ┌────────────────────────────────────────┐   │  │
        │  │  │     ECS Cluster                         │   │  │
        │  │  │  ┌──────────────────────────────────┐  │   │  │
        │  │  │  │ ECS Services (Fargate Launch)    │  │   │  │
        │  │  │  │                                  │  │   │  │
        │  │  │  │  • gateway-service     (Port 80) │  │   │  │
        │  │  │  │  • frontend-service   (Port 3000)│  │   │  │
        │  │  │  │  • catalog-service    (Port 3001)│  │   │  │
        │  │  │  │  • cart-service       (Port 3002)│  │   │  │
        │  │  │  │  • order-service      (Port 3003)│  │   │  │
        │  │  │  │  • payment-service    (Port 3004)│  │   │  │
        │  │  │  │  • notification-service(Port3005)│  │   │  │
        │  │  │  │                                  │  │   │  │
        │  │  │  │  (Each service has 2-3 tasks)    │  │   │  │
        │  │  │  └──────────────────────────────────┘  │   │  │
        │  │  │                                         │   │  │
        │  │  │  CloudWatch Logs for each service      │   │  │
        │  │  └─────────────────────────────────────────┘   │  │
        │  └──────────────────────────────────────────────────┘  │
        │                                                         │
        │  ┌──────────────────────────────────────────────────┐  │
        │  │     DATA LAYER (Private Subnets)                │  │
        │  │                                                  │  │
        │  │  ┌─────────────────────────────────────────┐   │  │
        │  │  │  RDS PostgreSQL Multi-AZ                │   │  │
        │  │  │  - Primary: us-east-1a                  │   │  │
        │  │  │  - Standby: us-east-1b                  │   │  │
        │  │  │  - Database: commerce                   │   │  │
        │  │  └─────────────────────────────────────────┘   │  │
        │  │                                                  │  │
        │  │  ┌─────────────────────────────────────────┐   │  │
        │  │  │  ElastiCache Redis Cluster              │   │  │
        │  │  │  - Primary + Replicas                   │   │  │
        │  │  │  - Port 6379                            │   │  │
        │  │  └─────────────────────────────────────────┘   │  │
        │  └──────────────────────────────────────────────────┘  │
        └─────────────────────────────────────────────────────────┘
                                 │
                ┌────────────────┼────────────────┐
                ↓                ↓                ↓
    ┌──────────────────┐  ┌────────────────┐  ┌──────────────────┐
    │   ECR Repositories│  │  CloudWatch   │  │  S3 (State File) │
    │  - All services   │  │  - Logs       │  │                  │
    │  - Images tagged  │  │  - Metrics    │  │  Terraform state │
    │  - Pull by ECS    │  │  - Alarms     │  │                  │
    └──────────────────┘  └────────────────┘  └──────────────────┘
```

---

## Service Architecture

### Frontend Service
- **Type**: Next.js React application
- **Port**: 3000 (internal), 80 (external via ALB)
- **Replicas**: 2
- **Storage**: None (stateless)
- **Dependencies**: None

### API Gateway Service
- **Type**: API Gateway / Reverse Proxy
- **Port**: 80
- **Replicas**: 2
- **Storage**: None
- **Dependencies**: All backend services

### Backend Microservices

#### Catalog Service
- **Port**: 3001
- **Database**: PostgreSQL (schema: catalog)
- **Replicas**: 2
- **Dependencies**: Database

#### Cart Service
- **Port**: 3002
- **Cache**: Redis
- **Replicas**: 2
- **Dependencies**: Redis, Catalog Service

#### Order Service
- **Port**: 3003
- **Database**: PostgreSQL (schema: order)
- **Replicas**: 2
- **Dependencies**: Database

#### Payment Service
- **Port**: 3004
- **Database**: None (stateless)
- **Replicas**: 1
- **Dependencies**: None

#### Notification Service
- **Port**: 3005
- **Database**: PostgreSQL (schema: notification)
- **Replicas**: 1
- **Dependencies**: Database

---

## Data Flow

```
1. USER REQUEST
   └─> Browser makes request to ALB DNS

2. ALB ROUTING
   └─> ALB receives HTTP request
   └─> Routes to appropriate ECS service based on path

3. SERVICE PROCESSING
   ├─> Frontend Service: Serves React UI
   ├─> Gateway Service: Routes API calls to backend services
   ├─> Backend Services: Process business logic
   │   ├─> Read/Write to PostgreSQL
   │   ├─> Cache in Redis
   │   └─> Call other services via service mesh

4. RESPONSE
   └─> Service responds through ALB
   └─> ALB returns response to user browser
```

---

## Deployment Pipeline

```
PHASE 1: BASE INFRASTRUCTURE
├─ Terraform Init
├─ Create VPC, Subnets, NAT Gateway
├─ Deploy RDS PostgreSQL
├─ Deploy ElastiCache Redis
├─ Create ECS Cluster (empty)
├─ Create ECR Repositories
├─ Setup Security Groups
└─ Configure ALB

PHASE 2: CONTAINERIZE SERVICES
├─ Build Docker images locally
├─ Tag images with ECR registry
├─ Push to ECR repositories
├─ Verify all images in ECR
└─ Document image tags

PHASE 3: DEPLOY SERVICES
├─ Create Task Definitions
├─ Deploy ECS Services
├─ Configure Target Groups
├─ Setup ALB listeners
├─ Configure auto-scaling
└─ Enable CloudWatch logging

PHASE 4: VERIFICATION & MONITORING
├─ Test endpoints
├─ Check service health
├─ Verify database connectivity
├─ Monitor logs in CloudWatch
└─ Setup alarms and alerts
```

---

## AWS Services Used

| Service | Purpose | Pricing Tier |
|---------|---------|--------------|
| **ECS Fargate** | Container orchestration | Pay per task (vCPU + Memory) |
| **ECR** | Container registry | $0.50/GB storage |
| **RDS PostgreSQL** | Relational database | db.t3.micro (eligible for free tier) |
| **ElastiCache** | In-memory cache | cache.t3.micro (eligible for free tier) |
| **Application Load Balancer** | Traffic distribution | $20/month + data processing |
| **CloudWatch** | Monitoring & logs | $0.50/GB logs ingested |
| **VPC / NAT** | Networking | $45/month for NAT Gateway |
| **API Gateway** | API management | $3.50/million requests |

**Estimated Total Monthly Cost**: $120-250 (depending on scale)

---

## Security Architecture

```
LAYER 1: Network Security
├─ VPC isolation
├─ Public/Private subnets
├─ Security groups (stateful firewalls)
├─ NACLs (network ACLs)
└─ NAT Gateway for private egress

LAYER 2: Container Security
├─ ECR image scanning
├─ IAM roles for ECS tasks
├─ No root privileges
└─ Read-only file systems

LAYER 3: Data Security
├─ RDS encryption at rest
├─ Secrets Manager for credentials
├─ VPC endpoints for AWS services
└─ TLS/SSL in transit

LAYER 4: Access Control
├─ IAM roles and policies
├─ API authentication/authorization
└─ CloudTrail audit logs
```

---

## High Availability & Disaster Recovery

### High Availability

- **Multi-AZ Deployment**: Services distributed across 2 availability zones
- **Auto-Scaling**: ECS services scale based on metrics
- **Load Balancing**: ALB distributes traffic across instances
- **RDS Multi-AZ**: Automatic failover for database
- **ElastiCache Replicas**: Automatic failover for cache

### Disaster Recovery

- **Terraform Infrastructure as Code**: Quick infrastructure rebuild
- **ECR Image Registry**: All application images stored centrally
- **RDS Automated Backups**: Daily backups retained for 30 days
- **Cross-AZ Replication**: Data replicated to another availability zone
- **Recovery Time Objective (RTO)**: < 15 minutes
- **Recovery Point Objective (RPO)**: < 1 day

---

## Scaling Strategy

### Horizontal Scaling

```
ECS Auto Scaling
├─ CPU Target: 70%
├─ Memory Target: 80%
├─ Min tasks: 2 per service
├─ Max tasks: 10 per service
└─ Scale up/down: 300 seconds

RDS Read Replicas (Optional)
└─ For read-heavy workloads

ElastiCache Replicas
└─ Automatic failover
```

### Vertical Scaling

```
Increase task resources
├─ vCPU: 256 MiB → 512 MiB → 1 vCPU → 2 vCPU
└─ Memory: Match to workload needs

Database scaling
└─ Upgrade RDS instance type
```

---

## Monitoring & Observability

### CloudWatch Metrics

- **ECS**: CPU, Memory, Task count
- **RDS**: CPU, Database connections, I/O
- **ElastiCache**: CPU, Evictions, Memory usage
- **ALB**: Request count, Response time, 4xx/5xx errors

### CloudWatch Logs

- Application logs from each ECS service
- ALB access logs
- RDS error logs
- VPC Flow Logs

### Custom Alarms

- High CPU utilization (> 80%)
- High memory usage (> 90%)
- Task failures
- Database connection errors
- API response time (> 5s)

### Dashboards

```
Main Dashboard
├─ Service health status
├─ Request/Response metrics
├─ Database performance
├─ Error rates
└─ Cost tracking
```

---

## Deployment Workflow Comparison

### Local Development (docker-compose)
```
Dev Machine
├─ PostgreSQL (local)
├─ Redis (local)
└─ All services (local containers)
```

### AWS Production (Terraform + ECS)
```
AWS Account
├─ RDS PostgreSQL (managed)
├─ ElastiCache Redis (managed)
├─ ECS Services (containerized, distributed)
├─ ALB (managed load balancing)
└─ CloudWatch (centralized logging)
```

---

## Key Differences Summary

| Aspect | Local Dev | AWS Production |
|--------|-----------|----------------|
| **Database** | Local PostgreSQL | RDS Multi-AZ |
| **Cache** | Local Redis | ElastiCache Cluster |
| **Networking** | localhost:port | ALB DNS + Security Groups |
| **Scaling** | Manual | Auto-scaling policies |
| **Monitoring** | Local logs | CloudWatch + Alarms |
| **Backup** | Manual | Automated daily |
| **Cost** | $0 | ~$150-250/month |
| **Availability** | Single machine | Multi-AZ redundancy |

---

## Environment Configuration

### Development (local docker-compose)
```
- Services accessible on localhost:3000-3005
- Database: postgres://localhost:5432
- Cache: redis://localhost:6379
- No authentication required
```

### Production (AWS)
```
- Frontend: http://alb-dns-name
- API Gateway: API Gateway URL
- Database: RDS endpoint (private)
- Cache: ElastiCache endpoint (private)
- All services behind security groups
- TLS/SSL for external traffic (optional)
```

---

## Deployment Troubleshooting Matrix

| Symptom | Likely Cause | Solution |
|---------|--------------|----------|
| Tasks stuck in PENDING | Insufficient capacity | Check security groups, subnet capacity |
| Tasks crash immediately | Docker image issue | Verify image in ECR, check logs |
| Services timeout | Network/security group | Verify inbound rules, check routing |
| Database connection fails | Subnet/security group | Verify DB subnet group, test connectivity |
| High latency | Under-scaled services | Enable auto-scaling, monitor metrics |
| Disk full errors | Log accumulation | Configure log rotation, increase EBS |

