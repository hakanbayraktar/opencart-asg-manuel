# OpenCart AWS Kurulumu - NFS Sunucu ile Manuel Rehber

> AWS Console üzerinden Auto Scaling, Load Balancer, RDS ve **NFS Sunucu** kullanarak OpenCart e-ticaret platformunu manuel olarak kurma rehberi

---

## İçindekiler

1. [Ön Hazırlık](#ön-hazırlık)
2. [Faz 1: Ağ Altyapısı](#faz-1-ağ-altyapısı)
3. [Faz 2: Güvenlik Grupları](#faz-2-güvenlik-grupları)
4. [Faz 3: IAM Rolleri](#faz-3-iam-rolleri)
5. [Faz 4: Bastion Host](#faz-4-bastion-host)
6. [Faz 5: RDS MySQL](#faz-5-rds-mysql)
7. [Faz 6: Veritabanı Yapılandırması](#faz-6-veritabanı-yapılandırması)
8. [Faz 7: NFS Sunucu Kurulumu (Bastion Üzerinde)](#faz-7-nfs-sunucu-kurulumu-bastion-üzerinde)
9. [Faz 8: Application Load Balancer](#faz-8-application-load-balancer)
10. [Faz 9: Launch Template](#faz-9-launch-template)
11. [Faz 10: Auto Scaling Group](#faz-10-auto-scaling-group)
12. [Faz 11: OpenCart Kurulumu](#faz-11-opencart-kurulumu)
13. [Faz 12: Test](#faz-12-test)

**🔧 Sorun Çözümleri:** [TROUBLESHOOTING.md](TROUBLESHOOTING.md) - Deployment sırasında sorun yaşarsanız bu rehbere bakın!

---

## Ön Hazırlık

Başlamadan önce aşağıdaki bilgileri hazırlayın:

- **AWS Bölgesi**: `us-east-1`
- **Proje Etiketi**: `opencart-nfs`
- **VPC Adı**: `opencart-nfs-vpc`
- **SSH Key Pair**: `ec2_ssh_key` (Faz 4'te oluşturulacak)
- **Instance Tipi**: `t3.micro` (tüm instance'lar)
- **Sunucu Limiti**: Maksimum 4 sunucu (Bastion/NFS + RDS + App x2)
- **Şifreler**: Güçlü şifreler oluşturun:
  - RDS Master Şifresi: `Admin123456`
  - OpenCart DB Kullanıcı Şifresi: `OcUser123456`
  - OpenCart Admin Şifresi: `Admin123!`

**NOT:** Bu lab versiyonunda AWS Secrets Manager kullanmıyoruz - şifreler launch template'de doğrudan tanımlanacak. Ayrıca, Bastion host aynı zamanda NFS sunucu olarak da kullanılacaktır.

---

## Faz 1: Ağ Altyapısı (VPC Wizard ile 5 Dakika)

### 1.1 VPC Wizard ile VPC Oluşturma

**VPC Console** → **Your VPCs** → **Create VPC**

**ÖNEMLİ:** Hızlı kurulum için VPC Wizard kullanın!

```yaml
Oluşturulacak kaynaklar: VPC and more

VPC ayarları:
  Name tag: opencart-nfs-vpc
  IPv4 CIDR block: 10.0.0.0/16
  IPv6 CIDR block: IPv6 CIDR bloğu yok
  Tenancy: Default

Availability Zone sayısı: 2
  - us-east-1a
  - us-east-1b

Public subnet sayısı: 2
  - us-east-1a'da public subnet: 10.0.1.0/24
  - us-east-1b'de public subnet: 10.0.2.0/24

Private subnet sayısı: 4
  - us-east-1a'da private subnet: 10.0.11.0/24 (App için)
  - us-east-1b'de private subnet: 10.0.12.0/24 (App için)
  - us-east-1a'da private subnet: 10.0.21.0/24 (DB için)
  - us-east-1b'de private subnet: 10.0.22.0/24 (DB için)

NAT gateway'ler: 1 AZ'de (maliyet tasarrufu için)
  Elastic IP allocation ID: Otomatik ayır

VPC endpoint'leri: None

DNS seçenekleri:
  ☑ Enable DNS hostnames
  ☑ Enable DNS resolution
```

**Create VPC** tıklayın

**Oluşturma için bekleyin:** ~3-5 dakika

VPC Wizard otomatik olarak oluşturur:

- ✅ DNS etkin VPC
- ✅ Internet Gateway (bağlı)
- ✅ 2 Public subnet (otomatik public IP etkin)
- ✅ 4 Private subnet
- ✅ Elastic IP'li NAT Gateway
- ✅ Route table'lar (public ve private route'lar yapılandırılmış)

### 1.2 Subnet'leri Yeniden Adlandırma (Opsiyonel)

VPC oluşturulduktan sonra subnet'leri yeniden adlandırın:

**Subnets** → Her subnet'i seçin → **Actions** → **Edit subnet settings**

- `opencart-nfs-vpc-subnet-public1-us-east-1a` → `opencart-nfs-public-a`
- `opencart-nfs-vpc-subnet-public2-us-east-1b` → `opencart-nfs-public-b`
- `opencart-nfs-vpc-subnet-private1-us-east-1a` → `opencart-nfs-app-a`
- `opencart-nfs-vpc-subnet-private2-us-east-1b` → `opencart-nfs-app-b`
- `opencart-nfs-vpc-subnet-private3-us-east-1a` → `opencart-nfs-db-a`
- `opencart-nfs-vpc-subnet-private4-us-east-1b` → `opencart-nfs-db-b`

### 1.3 🚨 KRİTİK: Private Route Table'ları Doğrulama

**ÖNEMLİ:** VPC Wizard bazen private subnet'lerin route table'larına NAT Gateway route'unu EKLEMEZ! Bu durumda private subnet'teki instance'lar internete çıkamaz ve user data script'leri çalışmaz!

**VPC Console** → **Route Tables**

#### App Subnet'leri için Route Table Kontrolü:

1. **opencart-nfs-app-a** subnet'inin route table'ını bulun:
   - Filters → "Explicit Subnet Associations" içinde `opencart-nfs-app-a` arayın
   - Veya subnet'i seçip → **Route table** sekmesinden route table'a tıklayın

2. **Routes** sekmesini kontrol edin. **MUTLAKA** şu route'lar olmalı:

```
Destination       Target                 Status
10.0.0.0/16       local                  active
0.0.0.0/0         nat-xxxxx              active  ← BU ÇOK KRİTİK!
```

3. **Eğer 0.0.0.0/0 → NAT Gateway route'u YOKSA:**

   **Edit routes** → **Add route**
   ```
   Destination: 0.0.0.0/0
   Target: NAT Gateway → (us-east-1a'daki NAT Gateway'i seçin)
   ```
   **Save changes**

4. **Aynı kontrolü opencart-nfs-app-b subnet için tekrarlayın!**

#### DB Subnet'leri için (Opsiyonel):

DB subnet'lerinin internete çıkması gerekmez ama RDS'ye yama uygulamak için NAT route ekleyebilirsiniz.

#### Hızlı Doğrulama Scripti (Bastion'dan çalıştırın):

```bash
REGION="us-east-1"

# NAT Gateway ID
NAT_GW=$(aws ec2 describe-nat-gateways \
  --region $REGION \
  --filter "Name=state,Values=available" \
  --query 'NatGateways[0].NatGatewayId' \
  --output text)

echo "NAT Gateway: $NAT_GW"

# App subnet'lerin route table'larını kontrol et
for SUBNET_NAME in opencart-nfs-app-a opencart-nfs-app-b; do
  echo "Checking $SUBNET_NAME..."

  SUBNET_ID=$(aws ec2 describe-subnets \
    --region $REGION \
    --filters "Name=tag:Name,Values=$SUBNET_NAME" \
    --query 'Subnets[0].SubnetId' \
    --output text)

  RT_ID=$(aws ec2 describe-route-tables \
    --region $REGION \
    --filters "Name=association.subnet-id,Values=$SUBNET_ID" \
    --query 'RouteTables[0].RouteTableId' \
    --output text)

  echo "  Subnet: $SUBNET_ID, Route Table: $RT_ID"

  # 0.0.0.0/0 route var mı kontrol et
  HAS_INTERNET=$(aws ec2 describe-route-tables \
    --region $REGION \
    --route-table-ids $RT_ID \
    --query 'RouteTables[0].Routes[?DestinationCidrBlock==`0.0.0.0/0`].NatGatewayId' \
    --output text)

  if [[ -z "$HAS_INTERNET" ]]; then
    echo "  ❌ HATA: 0.0.0.0/0 route YOK! Ekleniyor..."
    aws ec2 create-route \
      --region $REGION \
      --route-table-id $RT_ID \
      --destination-cidr-block 0.0.0.0/0 \
      --nat-gateway-id $NAT_GW
    echo "  ✅ Route eklendi"
  else
    echo "  ✅ Route var: $HAS_INTERNET"
  fi
done
```

**Hepsi bu! Ağ altyapısı hazır - private subnet'ler internete çıkabilir!**

---

## Faz 2: Güvenlik Grupları

**EC2 Console** → **Security Groups** → **Create security group**

### 2.1 Bastion Güvenlik Grubu

```
Security group name: opencart-nfs-bastion-sg
Description: Bastion host SSH erişimi ve NFS sunucu
VPC: opencart-nfs-vpc

Inbound rules:
  - Type: SSH, Protocol: TCP, Port: 22, Source: 0.0.0.0/0, Description: Her yerden SSH

Outbound rules:
  - Type: All traffic, Protocol: All, Port: All, Destination: 0.0.0.0/0

Tags:
  - Key: Name, Value: opencart-nfs-bastion-sg
```

**Create security group**

### 2.2 ALB Güvenlik Grubu

```
Security group name: opencart-nfs-alb-sg
Description: Application Load Balancer
VPC: opencart-nfs-vpc

Inbound rules:
  - Type: HTTP, Protocol: TCP, Port: 80, Source: 0.0.0.0/0, Description: İnternetten HTTP
  - Type: HTTPS, Protocol: TCP, Port: 443, Source: 0.0.0.0/0, Description: İnternetten HTTPS

Outbound rules:
  - Type: All traffic, Protocol: All, Port: All, Destination: 0.0.0.0/0

Tags:
  - Key: Name, Value: opencart-nfs-alb-sg
```

**Create security group**

### 2.3 App Güvenlik Grubu

```
Security group name: opencart-nfs-app-sg
Description: OpenCart uygulama sunucuları
VPC: opencart-nfs-vpc

Inbound rules:
  - Type: HTTP, Protocol: TCP, Port: 80, Source: opencart-nfs-alb-sg, Description: ALB'den HTTP
  - Type: SSH, Protocol: TCP, Port: 22, Source: opencart-nfs-bastion-sg, Description: Bastion'dan SSH
  - Type: NFS, Protocol: TCP, Port: 2049, Source: opencart-nfs-bastion-sg, Description: Bastion NFS sunucudan NFS

Outbound rules:
  - Type: All traffic, Protocol: All, Port: All, Destination: 0.0.0.0/0

Tags:
  - Key: Name, Value: opencart-nfs-app-sg
```

**Create security group**

**ÖNEMLİ:** App SG'ye NFS portunu (2049) eklemeyi unutmayın - App instance'lar Bastion'dan NFS mount edecek!

### 2.4 RDS Güvenlik Grubu

```
Security group name: opencart-nfs-db-sg
Description: RDS MySQL veritabanı
VPC: opencart-nfs-vpc

Inbound rules:
  - Type: MySQL/Aurora, Protocol: TCP, Port: 3306, Source: opencart-nfs-app-sg, Description: App'den MySQL
  - Type: MySQL/Aurora, Protocol: TCP, Port: 3306, Source: opencart-nfs-bastion-sg, Description: Bastion'dan MySQL

Outbound rules:
  - Type: All traffic, Protocol: All, Port: All, Destination: 0.0.0.0/0

Tags:
  - Key: Name, Value: opencart-nfs-db-sg
```

**Create security group**

**NOT:** Artık ayrı NFS sunucu güvenlik grubu kullanmıyoruz - Bastion SG hem SSH hem NFS için kullanılacak.

---

## Faz 3: IAM Rolleri

### 3.1 EC2 için IAM Role Oluşturma

**IAM Console** → **Roles** → **Create role**

```
Trusted entity type: AWS service
Use case: EC2
```

**Next**

**Policy'leri Ekle:**
- AmazonSSMManagedInstanceCore (arayın ve seçin)

**Next**

```
Role name: opencart-nfs-ec2-role
Description: OpenCart instance'ları için EC2 rolü
Tags:
  - Key: Name, Value: opencart-nfs-ec2-role
```

**Create role**

**NOT:** Secrets Manager kullanmadığımız için ekstra policy eklemeye gerek yok.

---

## Faz 4: Bastion Host

### 4.1 SSH Key Pair Oluşturma (yoksa)

**EC2 Console** → **Key Pairs** → **Create key pair**

```
Name: ec2_ssh_key
Key pair type: RSA
Private key file format: .pem
```

**Create key pair** → `.pem` dosyasını güvenli bir şekilde kaydedin

```bash
chmod 400 ec2_ssh_key.pem
```

### 4.2 Bastion Instance Başlatma

**Instances** → **Launch instances**

```
Name: opencart-nfs-bastion

Application and OS Images:
  Amazon Linux 2023 AMI (en son)

Instance type: t3.micro

Key pair: ec2_ssh_key

Network settings:
  VPC: opencart-nfs-vpc
  Subnet: opencart-nfs-public-a
  Auto-assign public IP: Enable
  Security group: opencart-nfs-bastion-sg

Advanced details:
  IAM instance profile: opencart-nfs-ec2-role

Tags:
  - Key: Name, Value: opencart-nfs-bastion
```

**Launch instance**

**Public IP'yi not edin** (örn: `52.23.245.109`)

### 4.3 Bastion SSH Erişimini Test Etme

Yerel makinenizden:

```bash
ssh -i ec2_ssh_key.pem ec2-user@52.23.245.109
```

### 4.4 SSH Key'i Bastion'a Kopyalama

Yerel makinenizden:

```bash
scp -i ec2_ssh_key.pem ec2_ssh_key.pem ec2-user@52.23.245.109:/home/ec2-user/
```

Bastion'da key izinlerini ayarlayın:

```bash
ssh -i ec2_ssh_key.pem ec2-user@52.23.245.109
chmod 400 ~/ec2_ssh_key.pem
```

### 4.5 Bastion'da NFS Sunucu Kurulumu

**ÖNEMLİ:** Bastion'ı NFS sunucu olarak da kullanacağız!

Bastion'a SSH ile bağlanın ve şu komutları çalıştırın:

```bash
# NFS sunucu paketini kur
sudo dnf install -y nfs-utils

# NFS paylaşım dizini oluştur
sudo mkdir -p /nfs/opencart

# İzinleri ayarla
sudo chmod -R 777 /nfs/opencart
sudo chown -R nobody:nobody /nfs/opencart

# Export ayarlarını yap (/etc/exports)
# ÖNEMLİ: VPC CIDR bloğunuzu kullanın! (opencart-nfs-vpc için 10.0.0.0/16)
sudo tee /etc/exports <<'EOF'
/nfs/opencart 10.0.0.0/16(rw,sync,no_root_squash,no_subtree_check)
EOF

# NFS sunucu servisini başlat
sudo systemctl enable nfs-server
sudo systemctl start nfs-server

# Export'ları uygula
sudo exportfs -ra

# Kontrol
sudo exportfs -v
sudo systemctl status nfs-server
```

**Çıktı şöyle olmalı:**
```
/nfs/opencart 	10.0.0.0/16(sync,wdelay,hide,no_subtree_check,sec=sys,rw,secure,no_root_squash,no_all_squash)
● nfs-server.service - NFS server and services
     Active: active (exited)
```

**Bastion'ın Private IP'sini not edin:**

```bash
# Private IP
curl -s http://169.254.169.254/latest/meta-data/local-ipv4
```

Örnek: `10.0.1.160` - Bu IP'yi Faz 9'da Launch Template'de kullanacaksınız!

### 4.6 Security Group Doğrulaması

**ÖNEMLİ:** App instance'ların Bastion'dan NFS mount edebilmesi için Faz 2'de App SG'ye port 2049'u açtığınızdan emin olun!

**EC2 Console** → **Security Groups** → **opencart-nfs-app-sg** seçin → **Inbound rules**

Şu kuralı görmelisiniz:
```
Type: NFS
Protocol: TCP
Port Range: 2049
Source: opencart-nfs-bastion-sg
Description: Bastion NFS sunucudan NFS
```

Eğer eksikse ekleyin:

**Inbound rules** → **Edit inbound rules** → **Add rule**

```
Type: NFS
Protocol: TCP
Port Range: 2049
Source: Custom → opencart-nfs-bastion-sg
Description: Bastion NFS sunucudan NFS
```

**Save rules**

✅ **Bastion artık hem jump host hem de NFS sunucu olarak hazır!**

---

## Faz 5: RDS MySQL

### 5.1 DB Subnet Group Oluşturma

**RDS Console** → **Subnet groups** → **Create DB subnet group**

```
Name: opencart-nfs-dbsubnet
Description: OpenCart NFS veritabanı subnet grubu
VPC: opencart-nfs-vpc

Subnet'leri ekle:
  Availability Zones: us-east-1a, us-east-1b
  Subnets:
    - opencart-nfs-db-a (10.0.21.0/24)
    - opencart-nfs-db-b (10.0.22.0/24)
```

**Create**

### 5.2 RDS MySQL Instance Oluşturma

**Databases** → **Create database**

```
Veritabanı oluşturma yöntemi: Standard create
Engine type: MySQL
Engine version: MySQL 8.0.35 (veya en son 8.0.x)

Templates: Free tier

Settings:
  DB instance identifier: opencart-nfs-mysql
  Master username: admin
  Master password: Admin123456
  Confirm password: Admin123456

DB instance class: db.t3.micro

Storage:
  Storage type: General Purpose SSD (gp3)
  Allocated storage: 20 GiB
  Storage autoscaling: Disable

Connectivity:
  Virtual private cloud (VPC): opencart-nfs-vpc
  DB subnet group: opencart-nfs-dbsubnet
  Public access: No
  VPC security group: Choose existing → opencart-nfs-db-sg
  Availability Zone: No preference

Database authentication: Password authentication

Additional configuration:
  Initial database name: opencart
  DB parameter group: default.mysql8.0
  Backup retention period: 0 days (lab için)
  Enable encryption: Disabled
  Enable Enhanced monitoring: Disabled
  Enable deletion protection: Disabled

Tags:
  - Key: Name, Value: opencart-nfs-mysql
```

**Create database**

Durum **Available** olana kadar bekleyin (5-10 dakika)

**Endpoint'i not edin** (örn: `opencart-nfs-mysql.c0x62o8m2a7p.us-east-1.rds.amazonaws.com`)

---

## Faz 6: Veritabanı Yapılandırması

### 6.1 MySQL Client Kurulumu

Bastion'a SSH ile bağlanın:

```bash
ssh -i ec2_ssh_key.pem ec2-user@<BASTION_PUBLIC_IP>
```

MySQL client kurun:

```bash
sudo dnf install -y mariadb105
```

### 6.2 OpenCart Database Oluşturma

**ÖNEMLİ:** RDS oluştururken `opencart` database'ini initial database olarak belirtmediyseniz, şimdi oluşturmalısınız!

RDS'ye bağlanın:

```bash
# RDS master kullanıcısı ile bağlan
mysql -h opencart-nfs-mysql.c0x62o8m2a7p.us-east-1.rds.amazonaws.com -u admin -p
```

**RDS master şifresini girin** (RDS oluştururken belirlediğiniz şifre)

SQL komutlarını çalıştırın:

```sql
-- OpenCart database'ini oluştur
CREATE DATABASE IF NOT EXISTS opencart CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Database'leri listele (opencart görünmeli)
SHOW DATABASES;

-- Çık
EXIT;
```

**Çıktı şöyle olmalı:**
```
+--------------------+
| Database           |
+--------------------+
| information_schema |
| mysql              |
| opencart           | ← Bu görünmeli!
| performance_schema |
| sys                |
+--------------------+
```

✅ OpenCart database'i hazır!

**NOT:** Bu lab kurulumunda `admin` kullanıcısını OpenCart için de kullanacağız. Ayrı kullanıcı oluşturmaya gerek yok.

---

## Faz 7: NFS Sunucu Kurulumu (Bastion Üzerinde)

**ÖNEMLİ:** Bu faz Faz 4'te zaten tamamlanmıştır!

Bastion host artık hem jump host hem de NFS sunucu olarak çalışmaktadır. Kurulum adımları:

✅ **Faz 4.5'te tamamlanan kurulum:**
- NFS sunucu paketi kuruldu (`nfs-utils`)
- NFS paylaşım dizini oluşturuldu (`/nfs/opencart`)
- Export ayarları yapılandırıldı (`/etc/exports`)
- NFS servisi başlatıldı ve aktif edildi
- VPC CIDR bloğu (10.0.0.0/16) için NFS paylaşımı açıldı

**Kurulum doğrulaması:**

Bastion'a SSH ile bağlanın ve kontrol edin:

```bash
# NFS servis durumu
sudo systemctl status nfs-server

# Export listesi
sudo exportfs -v

# NFS dizini
ls -la /nfs/opencart/

# Bastion Private IP (Launch Template için gerekli)
curl -s http://169.254.169.254/latest/meta-data/local-ipv4
```

**Beklenen çıktı:**
```
● nfs-server.service - NFS server and services
     Active: active (exited)

/nfs/opencart 	10.0.0.0/16(sync,wdelay,hide,no_subtree_check,sec=sys,rw,secure,no_root_squash,no_all_squash)

drwxrwxrwx. 2 nobody nobody 6 Oct 21 10:00 .

10.0.1.160  ← Bu IP'yi sonraki fazlarda kullanacaksınız!
```

**NFS Sunucu Mimarisi:**

```
┌─────────────────────────────────────┐
│   Bastion Host (t3.micro)          │
│   Public Subnet                     │
│                                     │
│   Roller:                           │
│   1. SSH Jump Host                  │
│   2. NFS Server (/nfs/opencart)    │
│                                     │
│   IP: 10.0.1.160 (örnek)           │
│   Port 22: SSH erişimi             │
│   Port 2049: NFS paylaşımı         │
└─────────────────────────────────────┘
           │
           │ NFS Mount (port 2049)
           ▼
┌─────────────────────────────────────┐
│   App Instances (Auto Scaling)     │
│   Private Subnet                    │
│                                     │
│   Mount: /mnt/nfs/opencart         │
│   → 10.0.1.160:/nfs/opencart       │
└─────────────────────────────────────┘
```

**Avantajları:**
- ✅ Sunucu sayısı azaltıldı (4 sunucu: Bastion/NFS + RDS + App x2)
- ✅ Maliyet optimizasyonu (ayrı NFS instance gerekmez)
- ✅ Bastion zaten 7/24 çalışıyor - NFS için ideal
- ✅ Public subnet'te olması problem değil (sadece private subnet'lerle paylaşım yapıyor)

**Dezavantajları:**
- ⚠️ Bastion yeniden başlatılırsa NFS paylaşımı da etkilenir
- ⚠️ Production ortamları için önerilmez (lab/test için idealdir)

✅ **NFS sunucu hazır! Sonraki faz: Application Load Balancer**

---

## Faz 8: Application Load Balancer

### 8.1 Target Group Oluşturma

**EC2 Console** → **Target Groups** → **Create target group**

```
Target type seçin: Instances

Target group name: opencart-nfs-tg
Protocol: HTTP
Port: 80
VPC: opencart-nfs-vpc

Health check protocol: HTTP
Health check path: /

Gelişmiş health check ayarları:
  Healthy threshold: 2
  Unhealthy threshold: 3
  Timeout: 5 saniye
  Interval: 30 saniye
  Success codes: 200

Tags:
  - Key: Name, Value: opencart-nfs-tg
```

**Next** → **Create target group** (henüz target kaydetmeyin)

### 8.2 Application Load Balancer Oluşturma

**Load Balancers** → **Create load balancer** → **Application Load Balancer**

```
Load balancer name: opencart-nfs-alb
Scheme: Internet-facing
IP address type: IPv4

Network mapping:
  VPC: opencart-nfs-vpc
  Eşlemeler:
    ☑ us-east-1a → opencart-nfs-public-a
    ☑ us-east-1b → opencart-nfs-public-b

Security groups:
  Varsayılanı kaldırın, seçin: opencart-nfs-alb-sg

Listeners and routing:
  Protocol: HTTP, Port: 80
  Default action: Forward to → opencart-nfs-tg

Tags:
  - Key: Name, Value: opencart-nfs-alb
```

**Create load balancer**

Durum **Active** olana kadar bekleyin (2-3 dakika)

**DNS adını not edin** (örn: `opencart-nfs-alb-123456789.us-east-1.elb.amazonaws.com`)

---

## Faz 9: Launch Template

### 9.1 Değişkenleri Hazırlama

Önce bu bilgileri toplayın:

```bash
NFS_SERVER_IP="10.0.1.160"  # Bastion Private IP (Faz 4.5'te not ettiniz)
RDS_ENDPOINT="opencart-nfs-mysql.c0x62o8m2a7p.us-east-1.rds.amazonaws.com"  # RDS Endpoint
ALB_DNS="opencart-nfs-alb-123456789.us-east-1.elb.amazonaws.com"  # ALB DNS
DB_USER="admin"  # RDS master username
DB_PASS="Admin123456"  # RDS master password
DB_NAME="opencart"
ADMIN_USER="admin"
ADMIN_PASS="Admin123!"  # OpenCart admin password
ADMIN_EMAIL="admin@example.com"
```

### 9.2 User Data Script Hazırlama

Aşağıdaki scripti hazırlayın (değişkenleri yukarıdaki değerlerle değiştirin):

```bash
#!/bin/bash
set -euo pipefail

# Loglama
exec > >(tee -a /var/log/user-data.log)
exec 2>&1
echo "=== OpenCart User Data Script Başladı: $(date) ==="

# Değişkenler - BUNLARI KENDİ DEĞERLERİNİZLE DEĞİŞTİRİN!
NFS_SERVER="10.0.1.160"  # Bastion Private IP
DB_HOST="opencart-nfs-mysql.c0x62o8m2a7p.us-east-1.rds.amazonaws.com"  # RDS Endpoint
DB_NAME="opencart"
DB_USER="admin"  # RDS master username
DB_PASS="Admin123456"  # RDS master password
ADMIN_USER="admin"
ADMIN_PASS="Admin123!"
ADMIN_EMAIL="admin@example.com"
ALB_DNS="opencart-nfs-alb-123456789.us-east-1.elb.amazonaws.com"  # ALB DNS
OPENCART_VER="4.0.2.3"

# Sistemi güncelle
dnf update -y

# Bağımlılıkları kur
dnf install -y nfs-utils httpd php php-fpm php-mysqlnd php-gd \
  php-xml php-mbstring php-zip php-cli unzip wget

# NFS mount et
mkdir -p /mnt/nfs/opencart
echo "${NFS_SERVER}:/nfs/opencart /mnt/nfs/opencart nfs defaults,_netdev 0 0" >> /etc/fstab
mount -t nfs ${NFS_SERVER}:/nfs/opencart /mnt/nfs/opencart

# OpenCart'ı indir ve kur (sadece NFS'de yoksa)
if [[ ! -f /mnt/nfs/opencart/config.php ]]; then
  echo "OpenCart ${OPENCART_VER} indiriliyor..."
  cd /tmp
  wget -q "https://github.com/opencart/opencart/releases/download/${OPENCART_VER}/opencart-${OPENCART_VER}.zip"
  unzip -q "opencart-${OPENCART_VER}.zip"

  # NFS'ye kopyala
  echo "OpenCart dosyaları NFS'ye kopyalanıyor..."
  cp -r "opencart-${OPENCART_VER}/upload/." /mnt/nfs/opencart/

  # İzinleri ayarla
  chown -R apache:apache /mnt/nfs/opencart
  chmod -R 755 /mnt/nfs/opencart
  chmod -R 777 /mnt/nfs/opencart/system/storage/
  chmod -R 777 /mnt/nfs/opencart/image/

  # Config dosyaları oluştur
  cat > /mnt/nfs/opencart/config.php <<EOF
<?php
// HTTP
define('HTTP_SERVER', 'http://${ALB_DNS}/');
define('HTTPS_SERVER', 'http://${ALB_DNS}/');

// DIR
define('DIR_APPLICATION', '/mnt/nfs/opencart/catalog/');
define('DIR_SYSTEM', '/mnt/nfs/opencart/system/');
define('DIR_IMAGE', '/mnt/nfs/opencart/image/');
define('DIR_STORAGE', '/mnt/nfs/opencart/system/storage/');
define('DIR_LANGUAGE', DIR_APPLICATION . 'language/');
define('DIR_TEMPLATE', DIR_APPLICATION . 'view/theme/');
define('DIR_CONFIG', DIR_SYSTEM . 'config/');
define('DIR_CACHE', DIR_STORAGE . 'cache/');
define('DIR_DOWNLOAD', DIR_STORAGE . 'download/');
define('DIR_LOGS', DIR_STORAGE . 'logs/');
define('DIR_MODIFICATION', DIR_STORAGE . 'modification/');
define('DIR_SESSION', DIR_STORAGE . 'session/');
define('DIR_UPLOAD', DIR_STORAGE . 'upload/');

// DB
define('DB_DRIVER', 'mysqli');
define('DB_HOSTNAME', '${DB_HOST}');
define('DB_USERNAME', '${DB_USER}');
define('DB_PASSWORD', '${DB_PASS}');
define('DB_DATABASE', '${DB_NAME}');
define('DB_PORT', '3306');
define('DB_PREFIX', 'oc_');
EOF

  cat > /mnt/nfs/opencart/admin/config.php <<EOF
<?php
// HTTP
define('HTTP_SERVER', 'http://${ALB_DNS}/admin/');
define('HTTP_CATALOG', 'http://${ALB_DNS}/');
define('HTTPS_SERVER', 'http://${ALB_DNS}/admin/');
define('HTTPS_CATALOG', 'http://${ALB_DNS}/');

// DIR
define('DIR_APPLICATION', '/mnt/nfs/opencart/admin/');
define('DIR_SYSTEM', '/mnt/nfs/opencart/system/');
define('DIR_IMAGE', '/mnt/nfs/opencart/image/');
define('DIR_STORAGE', '/mnt/nfs/opencart/system/storage/');
define('DIR_CATALOG', '/mnt/nfs/opencart/catalog/');
define('DIR_LANGUAGE', DIR_APPLICATION . 'language/');
define('DIR_TEMPLATE', DIR_APPLICATION . 'view/theme/');
define('DIR_CONFIG', DIR_SYSTEM . 'config/');
define('DIR_CACHE', DIR_STORAGE . 'cache/');
define('DIR_DOWNLOAD', DIR_STORAGE . 'download/');
define('DIR_LOGS', DIR_STORAGE . 'logs/');
define('DIR_MODIFICATION', DIR_STORAGE . 'modification/');
define('DIR_SESSION', DIR_STORAGE . 'session/');
define('DIR_UPLOAD', DIR_STORAGE . 'upload/');

// DB
define('DB_DRIVER', 'mysqli');
define('DB_HOSTNAME', '${DB_HOST}');
define('DB_USERNAME', '${DB_USER}');
define('DB_PASSWORD', '${DB_PASS}');
define('DB_DATABASE', '${DB_NAME}');
define('DB_PORT', '3306');
define('DB_PREFIX', 'oc_');

// OpenCart API
define('OPENCART_SERVER', 'https://www.opencart.com/');
EOF

  echo "OpenCart dosyaları NFS'de hazırlandı"
fi

# Apache yapılandır
cat > /etc/httpd/conf.d/opencart.conf <<'EOF'
<VirtualHost *:80>
    DocumentRoot /mnt/nfs/opencart

    <Directory /mnt/nfs/opencart>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog /var/log/httpd/opencart_error.log
    CustomLog /var/log/httpd/opencart_access.log combined
</VirtualHost>
EOF

# PHP ayarları
cat > /etc/php.d/99-opencart.ini <<'EOF'
upload_max_filesize = 32M
post_max_size = 32M
max_execution_time = 300
max_input_time = 300
memory_limit = 256M
session.gc_maxlifetime = 3600
EOF

# Servisleri başlat
systemctl enable httpd php-fpm
systemctl restart php-fpm
systemctl restart httpd

# OpenCart CLI kurulumu (sadece install dizini varsa)
if [[ -d /mnt/nfs/opencart/install && ! -f /mnt/nfs/opencart/.installed ]]; then
  echo "OpenCart CLI kurulumu çalıştırılıyor..."
  sleep 10

  cd /mnt/nfs/opencart
  php install/cli_install.php install \
    --db_hostname "$DB_HOST" \
    --db_username "$DB_USER" \
    --db_password "$DB_PASS" \
    --db_database "$DB_NAME" \
    --db_driver mysqli \
    --db_prefix oc_ \
    --username "$ADMIN_USER" \
    --password "$ADMIN_PASS" \
    --email "$ADMIN_EMAIL" \
    --http_server "http://${ALB_DNS}/" 2>&1 | tee /var/log/opencart-install.log

  if grep -q "SUCCESS" /var/log/opencart-install.log; then
    echo "OpenCart kurulumu başarılı!"
    rm -rf /mnt/nfs/opencart/install
    chmod 644 /mnt/nfs/opencart/config.php
    chmod 644 /mnt/nfs/opencart/admin/config.php
    touch /mnt/nfs/opencart/.installed
    echo "Kurulum tamamlandı: $(date)" > /mnt/nfs/opencart/.installed
    echo "✓ OpenCart hazır! Erişim: http://${ALB_DNS}/"
  else
    echo "HATA: OpenCart kurulumu başarısız"
  fi
else
  echo "OpenCart zaten kurulu veya install dizini bulunamadı"
fi

echo "=== OpenCart User Data Script Tamamlandı: $(date) ==="
```

### 9.3 Launch Template Oluşturma

**EC2 Console** → **Launch Templates** → **Create launch template**

```
Launch template name: opencart-nfs-lt
Template version description: OpenCart NFS v1
Auto Scaling guidance: ☑ Kılavuz sağla

Application and OS Images:
  Amazon Linux 2023 AMI (en son)

Instance type: t3.micro

Key pair: ec2_ssh_key

Network settings:
  Subnet: Launch template'e ekleme
  Security groups: opencart-nfs-app-sg

Advanced details:
  IAM instance profile: opencart-nfs-ec2-role
  User data: (yukarıdaki scripti yapıştırın - değişkenleri değiştirmeyi unutmayın!)

Tags:
  - Resource types: Instances, Volumes
  - Key: Name, Value: opencart-nfs-app
```

**Create launch template**

---

## Faz 10: Auto Scaling Group

### 10.1 Auto Scaling Group Oluşturma

**EC2 Console** → **Auto Scaling Groups** → **Create Auto Scaling group**

**Adım 1: Launch template seçin**
```
Auto Scaling group name: opencart-nfs-asg
Launch template: opencart-nfs-lt (en son sürüm)
```

**Next**

**Adım 2: Instance launch seçenekleri**
```
VPC: opencart-nfs-vpc

Availability Zones ve subnet'ler:
  ☑ opencart-nfs-app-a (us-east-1a)
  ☑ opencart-nfs-app-b (us-east-1b)
```

**Next**

**Adım 3: Gelişmiş seçenekleri yapılandır**
```
Load balancing:
  ☑ Mevcut bir load balancer'a bağla
  ☑ Load balancer target gruplarınızdan seçin
  Target groups: opencart-nfs-tg

Health checks:
  ☑ Elastic Load Balancing health check'lerini aç
  Health check grace period: 300 saniye

Ek ayarlar:
  ☑ CloudWatch içinde grup metriklerini toplamayı etkinleştir
```

**Next**

**Adım 4: Grup boyutu ve scaling yapılandır**

```
Grup boyutu (Lab limiti için):
  Desired capacity: 1
  Minimum capacity: 1
  Maximum capacity: 2
```

**ÖNEMLİ: Scaling Policy Oluştur** (bu adımı atlamayın!)

```
Scaling policies:
  ☑ Target tracking scaling policy (seçili olmalı)

  Scaling policy name: opencart-cpu-scaling-policy
  Metric type: Average CPU utilization
  Target value: 70
  Instances need: 300 (saniye - warm up period)

  ☐ Disable scale-in (işaretsiz olmalı - scale-in açık olsun)
```

**⚠️ UYARI:** Scaling policy oluşturmazsanız ASG otomatik scale-out yapmaz!

**Alternatif: AWS CLI ile Scaling Policy Oluşturma** (ASG oluşturduktan sonra):

```bash
aws autoscaling put-scaling-policy \
  --auto-scaling-group-name opencart-nfs-asg \
  --policy-name opencart-cpu-scaling-policy \
  --policy-type TargetTrackingScaling \
  --target-tracking-configuration '{
    "PredefinedMetricSpecification": {
      "PredefinedMetricType": "ASGAverageCPUUtilization"
    },
    "TargetValue": 70.0
  }' \
  --region us-east-1
```

**Next**

**Adım 5: Bildirim ekle (opsiyonel)**

Atlayın

**Next**

**Adım 6: Etiket ekle**
```
Key: Name
Value: opencart-nfs-app
```

**Next**

**Adım 7: İncele**

**Create Auto Scaling group**

Instance'ların başlatılmasını ve target group'ta **Healthy** olmasını bekleyin (5-10 dakika)

---

## Faz 11: OpenCart Kurulumu

**Müjde!** OpenCart kurulumu artık user data scriptinde tamamen otomatik. CLI installer ilk instance başlatıldığında otomatik olarak çalışıyor.

### 11.1 Kurulum İlerlemesini İzleme (Opsiyonel)

Bastion'a SSH ile bağlanın:

```bash
ssh -i ec2_ssh_key.pem ec2-user@<BASTION_PUBLIC_IP>
```

App instance IP'sini bulun:

```bash
# ASG instance listesi
aws ec2 describe-instances --region us-east-1 \
  --filters "Name=tag:aws:autoscaling:groupName,Values=opencart-nfs-asg" \
            "Name=instance-state-name,Values=running" \
  --query 'Reservations[].Instances[].[InstanceId,PrivateIpAddress,State.Name]' \
  --output table
```

App instance'a SSH:

```bash
ssh -i ~/ec2_ssh_key.pem ec2-user@<APP_PRIVATE_IP>
```

Logları izleyin:

```bash
# User data ilerlemesi
sudo tail -f /var/log/user-data.log

# OpenCart kurulum logu
sudo tail -f /var/log/opencart-install.log
```

### 11.2 Kurulum Doğrulama

User data scripti otomatik olarak:

✅ NFS mount eder (Bastion'dan /nfs/opencart)
✅ OpenCart'ı indirir ve kurar
✅ Veritabanı bağlantısını yapılandırır
✅ CLI installer'ı çalıştırır
✅ Install dizinini siler
✅ Config dosyalarını güvenli hale getirir

**Bekleme süresi:** Instance başlatıldıktan ~5-8 dakika sonra

### 11.3 OpenCart'a Erişim

```bash
# ALB DNS'ini al
aws elbv2 describe-load-balancers --region us-east-1 \
  --query "LoadBalancers[?starts_with(LoadBalancerName, 'opencart-nfs-alb')].DNSName | [0]" \
  --output text
```

Tarayıcıda açın:

```
Mağaza: http://opencart-nfs-alb-123456789.us-east-1.elb.amazonaws.com/
Admin: http://opencart-nfs-alb-123456789.us-east-1.elb.amazonaws.com/admin/
```

**Admin Girişi:**
- Kullanıcı adı: `admin`
- Şifre: `Admin123!`

---

## Faz 12: Test

### 12.1 Auto Scaling Testi

Bastion'dan app instance'a SSH ile bağlanın ve CPU stress çalıştırın:

```bash
ssh -i ec2_ssh_key.pem ec2-user@<BASTION_IP>
ssh -i ~/ec2_ssh_key.pem ec2-user@<APP_PRIVATE_IP>

# Stress tool kur
sudo dnf install -y stress-ng

# AGRESIF CPU stress - %90+ CPU kullanımı için (5 dakika)
# Tüm CPU core'larını + memory stress + IO stress
stress-ng --cpu 0 --cpu-method all --vm 2 --vm-bytes 512M --timeout 300s --metrics-brief

# VEYA sadece pure CPU stress (%100 load):
# stress-ng --cpu 4 --cpu-load 100 --timeout 300s
```

### 12.2 ASG İzleme

Başka bir terminal'den:

```bash
# ASG durumunu izle
watch -n 30 'aws autoscaling describe-auto-scaling-groups --region us-east-1 \
  --auto-scaling-group-names opencart-nfs-asg \
  --query "AutoScalingGroups[0].[MinSize,MaxSize,DesiredCapacity,length(Instances)]" \
  --output table'
```

CPU > %70 olduğunda ~3-5 dakika sonra 2. instance başlamalı.

### 12.3 NFS Paylaşımını Test Etme

Her iki app instance'a da SSH ile bağlanın:

```bash
# Instance 1
ls -la /mnt/nfs/opencart/

# Instance 2
ls -la /mnt/nfs/opencart/

# Dosya oluştur
echo "Test from instance 1" | sudo tee /mnt/nfs/opencart/test.txt

# Diğer instance'dan kontrol et
cat /mnt/nfs/opencart/test.txt
```

Her iki instance da aynı dosyaları görmeli! ✅

---

## Özet

OpenCart'ı AWS'de **NFS sunucu (Bastion üzerinde)** kullanarak başarıyla deploy ettiniz:

✅ **Ağ**: VPC, public/private subnet'ler, NAT Gateway
✅ **Güvenlik**: 4 güvenlik grubu (Bastion/NFS, ALB, App, RDS)
✅ **Depolama**: NFS sunucu (Bastion host üzerinde /nfs/opencart)
✅ **Veritabanı**: RDS MySQL 8.0 (db.t3.micro)
✅ **Erişim**: Bastion host (SSH jump + NFS server)
✅ **Hesaplama**: Auto Scaling Group (Min:1, Desired:1, Max:2)
✅ **Load Balancer**: Application Load Balancer
✅ **Uygulama**: OpenCart 4.0.2.3 kuruldu ve güvenli hale getirildi

**Toplam Sunucu Sayısı:** Maksimum 4 sunucu (Bastion limiti için optimize edildi!)
- 1x Bastion/NFS Server (t3.micro) - Dual role: Jump host + NFS server
- 1x RDS (db.t3.micro)
- 1-2x App Instances (t3.micro)

**Toplam Manuel Kurulum Süresi:** ~40-50 dakika

**Aylık AWS Maliyetleri (us-east-1):**
- EC2 t3.micro Bastion/NFS (1): ~$7.50
- EC2 t3.micro App (1-2): ~$7.50-15
- RDS db.t3.micro: ~$15 (Single-AZ)
- ALB: ~$16
- NAT Gateway: ~$32
- Data transfer: ~$5-10

**Toplam: ~$83-96/ay** (Ayrı NFS sunucu olmadan ~$10 tasarruf!)

---

## EFS vs NFS Sunucu Karşılaştırması

| Özellik | EFS | NFS Sunucu (Bastion) |
|---------|-----|----------------------|
| Kurulum | Yönetilen servis | Manuel kurulum |
| Maliyet | ~$30/ay (100GB) | $0 (Bastion zaten var) |
| Yönetim | AWS yönetir | Siz yönetirsiniz |
| Yedekleme | Otomatik | Manuel |
| Ölçeklenebilirlik | Otomatik | Manuel (disk ekleme) |
| Performans | Yüksek | t3.micro ile sınırlı |
| HA/DR | Multi-AZ otomatik | Tek AZ (manuel HA gerekli) |
| Sunucu sayısı | Ayrı kaynak | Bastion ile birlikte |

**NFS Sunucu (Bastion üzerinde) Ne Zaman Kullanılmalı:**
- ✅ Sunucu limiti varsa (lab ortamları)
- ✅ Maliyet optimizasyonu (ayrı NFS instance gerekmez)
- ✅ Küçük dosya boyutları (<50GB)
- ✅ Öğrenme amaçlı
- ✅ Bastion zaten 7/24 çalışıyorsa

**EFS Ne Zaman Kullanılmalı:**
- ✅ Production ortamları
- ✅ Yüksek availability gerekli
- ✅ Büyük dosya boyutları
- ✅ Otomatik ölçekleme gerekli
- ✅ Multi-AZ dayanıklılığı gerekli

---

## Temizlik

Tüm kaynakları silmek için:

1. Auto Scaling Group'u sil
2. Launch Template'i sil
3. Load Balancer & Target Group'u sil
4. Bastion/NFS instance'ını sonlandır
5. RDS instance'ını sil (final snapshot atla)
6. DB subnet group'u sil
7. Route Table'ları sil (custom olanlar)
8. NAT Gateway'i sil (5 dakika bekle)
9. Elastic IP'leri serbest bırak
10. Subnet'leri sil
11. Güvenlik gruplarını sil
12. Internet Gateway'i ayır ve sil
13. VPC'yi sil
14. IAM role'ü sil
15. SSH key pair'i sil

**ÖNEMLİ:** Bağımlılık hatalarından kaçınmak için bu sırayla silin.

---

## Sorun Giderme

### Sorun: NFS mount edilmiyor

**Kontrol edin:**
```bash
# Bastion/NFS sunucuda
sudo systemctl status nfs-server
sudo exportfs -v

# App instance'da
sudo mount -v -t nfs 10.0.1.160:/nfs/opencart /mnt/nfs/opencart
```

**Güvenlik grubu kontrol:**
- App SG: Bastion SG'den port 2049 açık mı?
- Faz 2.3'te doğru yapılandırıldığından emin olun

**Network kontrol:**
```bash
# App instance'dan Bastion'a NFS portu erişimi test et
nc -zv 10.0.1.160 2049
```

### Sorun: OpenCart hata veriyor

**Config dosyalarını kontrol edin:**
```bash
cat /mnt/nfs/opencart/config.php
ls -la /mnt/nfs/opencart/
```

**İzinler:**
```bash
sudo chown -R apache:apache /mnt/nfs/opencart
sudo chmod -R 755 /mnt/nfs/opencart
sudo chmod -R 777 /mnt/nfs/opencart/system/storage/
```

### Sorun: 2. instance scale-out olmuyor

**CloudWatch metriklerini kontrol edin:**
```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/EC2 \
  --metric-name CPUUtilization \
  --dimensions Name=AutoScalingGroupName,Value=opencart-nfs-asg \
  --start-time $(date -u -d '10 minutes ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 300 \
  --statistics Average \
  --region us-east-1
```

**Scaling policy kontrol:**
```bash
aws autoscaling describe-policies \
  --auto-scaling-group-name opencart-nfs-asg \
  --region us-east-1
```

### Sorun: Bastion yeniden başlatıldıktan sonra NFS çalışmıyor

**NFS servisini kontrol edin:**
```bash
# Bastion'a SSH ile bağlanın
sudo systemctl status nfs-server

# Çalışmıyorsa başlatın
sudo systemctl start nfs-server

# Export'ları yeniden yükleyin
sudo exportfs -ra
```

---

**Yazar:** OpenCart AWS NFS Deployment Rehberi
**Versiyon:** 2.0 - Bastion/NFS birleşik kurulum
**Last Updated:** 2025-10-21
