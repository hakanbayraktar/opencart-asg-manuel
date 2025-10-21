# OpenCart AWS NFS Deployment - Adım Adım Checklist

> Bu checklist'i takip ederek tüm deployment'ı eksiksiz tamamlayabilirsiniz

**🔧 Sorun mu yaşıyorsunuz?** → [TROUBLESHOOTING.md](TROUBLESHOOTING.md) rehberine bakın!

---

## ✅ Deployment Kontrol Listesi

### 📋 Hazırlık

- [ ] AWS hesabı ve erişim var
- [ ] AWS CLI kurulu ve yapılandırılmış
- [ ] Region seçildi: `us-east-1` (veya tercih edilen)
- [ ] SSH key pair için ad belirlendi: `ec2_ssh_key`

---

### 🌐 Faz 1: VPC ve Ağ (5 dakika)

- [ ] VPC Console → Create VPC → "VPC and more" seçildi
- [ ] VPC adı: `opencart-nfs-vpc`
- [ ] CIDR: `10.0.0.0/16`
- [ ] Availability Zones: 2 (us-east-1a, us-east-1b)
- [ ] Public subnets: 2
- [ ] Private subnets: 4
- [ ] NAT Gateway: 1 (maliyet tasarrufu için)
- [ ] DNS hostnames: Enabled
- [ ] VPC oluşturuldu ve **Active**
- [ ] Subnet'ler yeniden adlandırıldı (opsiyonel)

---

### 🔒 Faz 2: Security Groups (10 dakika)

- [ ] **Bastion SG** oluşturuldu:
  - Inbound: SSH (22) from 0.0.0.0/0
- [ ] **ALB SG** oluşturuldu:
  - Inbound: HTTP (80), HTTPS (443) from 0.0.0.0/0
- [ ] **App SG** oluşturuldu:
  - Inbound: HTTP (80) from ALB-SG
  - Inbound: SSH (22) from Bastion-SG
  - **Inbound: NFS (2049) from Bastion-SG** ← ÖNEM LI!
- [ ] **RDS SG** oluşturuldu:
  - Inbound: MySQL (3306) from App-SG
  - Inbound: MySQL (3306) from Bastion-SG
- [ ] Tüm SG'ler oluşturuldu ve doğrulandı

---

### 🔑 Faz 3: IAM Role (3 dakika)

- [ ] IAM Role oluşturuldu: `opencart-nfs-ec2-role`
- [ ] Trusted entity: EC2
- [ ] Policy eklendi: `AmazonSSMManagedInstanceCore`
- [ ] Instance Profile otomatik oluşturuldu

---

### 🗄️ Faz 4: RDS MySQL (10 dakika)

- [ ] DB Subnet Group oluşturuldu: `opencart-nfs-dbsubnet`
  - DB private subnet'ler seçildi (db-a, db-b)
- [ ] RDS Instance başlatıldı:
  - Identifier: `opencart-nfs-mysql`
  - Engine: MySQL 8.0.x
  - Instance class: `db.t3.micro`
  - Username: `admin`
  - Password: `Admin123456`
  - Initial database: `opencart`
  - VPC: opencart-nfs-vpc
  - Subnet group: opencart-nfs-dbsubnet
  - Security group: opencart-nfs-db-sg
  - Public access: No
  - Backup: 0 days (lab için)
- [ ] RDS Status: **Available**
- [ ] **RDS Endpoint not edildi**: `opencart-nfs-mysql.xxxxx.us-east-1.rds.amazonaws.com`

---

### 🖥️ Faz 5: Bastion Host + NFS Server (10 dakika)

#### 5.1 SSH Key Pair

- [ ] Key pair oluşturuldu: `ec2_ssh_key`
- [ ] `.pem` dosyası indirildi ve güvenli yerde saklandı
- [ ] İzinler ayarlandı: `chmod 400 ec2_ssh_key.pem`

#### 5.2 Bastion Instance

- [ ] Bastion instance başlatıldı:
  - Name: `opencart-nfs-bastion`
  - AMI: Amazon Linux 2023
  - Instance type: `t3.micro`
  - Key pair: `ec2_ssh_key`
  - VPC: opencart-nfs-vpc
  - Subnet: opencart-nfs-public-a
  - Auto-assign public IP: Enable
  - Security group: opencart-nfs-bastion-sg
  - IAM role: opencart-nfs-ec2-role
- [ ] Instance Status: **Running**
- [ ] **Bastion Public IP not edildi**: `52.x.x.x`
- [ ] **Bastion Private IP not edildi**: `172.31.x.x`

#### 5.3 SSH Testi

- [ ] Bastion'a SSH bağlantısı başarılı:
  ```bash
  ssh -i ec2_ssh_key.pem ec2-user@<BASTION_PUBLIC_IP>
  ```

#### 5.4 SSH Key Kopyalama

- [ ] Key bastion'a kopyalandı:
  ```bash
  scp -i ec2_ssh_key.pem ec2_ssh_key.pem ec2-user@<BASTION_PUBLIC_IP>:~/
  ```
- [ ] Bastion'da key izinleri ayarlandı:
  ```bash
  chmod 400 ~/ec2_ssh_key.pem
  ```

#### 5.5 NFS Server Kurulumu (Bastion'da)

- [ ] NFS paketleri kuruldu:
  ```bash
  sudo dnf install -y nfs-utils
  ```
- [ ] NFS dizini oluşturuldu:
  ```bash
  sudo mkdir -p /nfs/opencart
  sudo chmod -R 777 /nfs/opencart
  sudo chown -R nobody:nobody /nfs/opencart
  ```
- [ ] Export ayarları yapıldı:
  ```bash
  sudo tee /etc/exports <<'EOF'
  /nfs/opencart 172.31.0.0/16(rw,sync,no_root_squash,no_subtree_check)
  EOF
  ```
- [ ] NFS servisi başlatıldı:
  ```bash
  sudo systemctl enable nfs-server
  sudo systemctl start nfs-server
  sudo exportfs -ra
  ```
- [ ] NFS servisi kontrol edildi:
  ```bash
  sudo systemctl status nfs-server  # Active olmalı
  sudo exportfs -v  # /nfs/opencart görünmeli
  ```

#### 5.6 Security Group - NFS Port

- [ ] App SG'ye NFS portu eklendi:
  - Type: NFS
  - Port: 2049
  - Source: Bastion IP (`172.31.x.x/32`) veya Bastion-SG
  - Description: NFS from Bastion

---

### 💾 Faz 6: Veritabanı Yapılandırması (5 dakika)

- [ ] MySQL client kuruldu (Bastion'da):
  ```bash
  sudo dnf install -y mariadb105
  ```
- [ ] RDS'ye bağlantı testi yapıldı:
  ```bash
  mysql -h <RDS_ENDPOINT> -u admin -pAdmin123456
  ```
- [ ] OpenCart DB kullanıcısı oluşturuldu:
  ```sql
  CREATE USER 'oc_user'@'%' IDENTIFIED BY 'OcUser123456';
  GRANT ALL PRIVILEGES ON opencart.* TO 'oc_user'@'%';
  FLUSH PRIVILEGES;
  SELECT User, Host FROM mysql.user WHERE User='oc_user';
  EXIT;
  ```
- [ ] Kullanıcı oluşturuldu ve doğrulandı

---

### ⚖️ Faz 7: Application Load Balancer (5 dakika)

#### 7.1 Target Group

- [ ] Target Group oluşturuldu:
  - Name: `opencart-nfs-tg`
  - Protocol: HTTP, Port: 80
  - VPC: opencart-nfs-vpc
  - Health check path: `/`
  - Healthy threshold: 2
  - Unhealthy threshold: 3
  - Interval: 30s

#### 7.2 ALB

- [ ] ALB oluşturuldu:
  - Name: `opencart-nfs-alb`
  - Scheme: Internet-facing
  - VPC: opencart-nfs-vpc
  - Subnets: opencart-nfs-public-a, opencart-nfs-public-b
  - Security group: opencart-nfs-alb-sg
  - Listener: HTTP:80 → opencart-nfs-tg
- [ ] ALB Status: **Active**
- [ ] **ALB DNS not edildi**: `opencart-nfs-alb-xxxxx.us-east-1.elb.amazonaws.com`

---

### 🚀 Faz 8: Launch Template (10 dakika)

#### 8.1 Değişkenleri Hazırla

Aşağıdaki bilgileri topla:

```bash
NFS_SERVER="172.31.x.x"  # Bastion Private IP
RDS_ENDPOINT="opencart-nfs-mysql.xxxxx.us-east-1.rds.amazonaws.com"
ALB_DNS="opencart-nfs-alb-xxxxx.us-east-1.elb.amazonaws.com"
```

#### 8.2 Launch Template Oluştur

- [ ] Launch Template oluşturuldu:
  - Name: `opencart-nfs-lt`
  - AMI: Amazon Linux 2023
  - Instance type: `t3.micro`
  - Key pair: `ec2_ssh_key`
  - Security group: opencart-nfs-app-sg
  - IAM instance profile: opencart-nfs-ec2-role
  - User data: ✅ Aşağıdaki script yapıştırıldı VE değişkenler düzenlendi

**User Data Script:** (Değişkenleri değiştir!)

```bash
#!/bin/bash
set -euo pipefail

exec > >(tee -a /var/log/user-data.log)
exec 2>&1
echo "=== OpenCart User Data Script Başladı: $(date) ==="

# DEĞİŞKENLER - BURALARIKEND İ DEĞERLERİNLE DEĞİŞTİR!
NFS_SERVER="172.31.x.x"  # ← Bastion Private IP
DB_HOST="opencart-nfs-mysql.xxxxx.rds.amazonaws.com"  # ← RDS Endpoint
DB_NAME="opencart"
DB_USER="oc_user"
DB_PASS="OcUser123456"
ADMIN_USER="admin"
ADMIN_PASS="Admin123!"
ADMIN_EMAIL="admin@example.com"
ALB_DNS="opencart-nfs-alb-xxxxx.elb.amazonaws.com"  # ← ALB DNS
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
  cd /tmp
  wget -q "https://github.com/opencart/opencart/releases/download/${OPENCART_VER}/opencart-${OPENCART_VER}.zip"
  unzip -q "opencart-${OPENCART_VER}.zip"
  cp -r "opencart-${OPENCART_VER}/upload/." /mnt/nfs/opencart/
  chown -R apache:apache /mnt/nfs/opencart
  chmod -R 755 /mnt/nfs/opencart
  chmod -R 777 /mnt/nfs/opencart/system/storage/
  chmod -R 777 /mnt/nfs/opencart/image/

  cat > /mnt/nfs/opencart/config.php <<EOF
<?php
define('HTTP_SERVER', 'http://${ALB_DNS}/');
define('HTTPS_SERVER', 'http://${ALB_DNS}/');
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
define('HTTP_SERVER', 'http://${ALB_DNS}/admin/');
define('HTTP_CATALOG', 'http://${ALB_DNS}/');
define('HTTPS_SERVER', 'http://${ALB_DNS}/admin/');
define('HTTPS_CATALOG', 'http://${ALB_DNS}/');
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
define('DB_DRIVER', 'mysqli');
define('DB_HOSTNAME', '${DB_HOST}');
define('DB_USERNAME', '${DB_USER}');
define('DB_PASSWORD', '${DB_PASS}');
define('DB_DATABASE', '${DB_NAME}');
define('DB_PORT', '3306');
define('DB_PREFIX', 'oc_');
define('OPENCART_SERVER', 'https://www.opencart.com/');
EOF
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

# OpenCart CLI kurulumu
if [[ -d /mnt/nfs/opencart/install && ! -f /mnt/nfs/opencart/.installed ]]; then
  sleep 10
  cd /mnt/nfs/opencart
  php install/cli_install.php install \
    --db_hostname "$DB_HOST" \
    --db_username "$ADMIN_USER" \
    --db_password "$ADMIN_PASS" \
    --db_database "$DB_NAME" \
    --db_driver mysqli \
    --db_prefix oc_ \
    --username "$ADMIN_USER" \
    --password "$ADMIN_PASS" \
    --email "$ADMIN_EMAIL" \
    --http_server "http://${ALB_DNS}/" 2>&1 | tee /var/log/opencart-install.log

  if grep -q "SUCCESS" /var/log/opencart-install.log; then
    rm -rf /mnt/nfs/opencart/install
    chmod 644 /mnt/nfs/opencart/config.php
    chmod 644 /mnt/nfs/opencart/admin/config.php
    touch /mnt/nfs/opencart/.installed
  fi
fi

echo "=== OpenCart User Data Script Tamamlandı: $(date) ==="
```

- [ ] **User data'daki 3 değişken düzenlendi:**
  - `NFS_SERVER` ← Bastion Private IP
  - `DB_HOST` ← RDS Endpoint
  - `ALB_DNS` ← ALB DNS

---

### 📈 Faz 9: Auto Scaling Group (5 dakika)

- [ ] ASG oluşturuldu:
  - Name: `opencart-nfs-asg`
  - Launch template: `opencart-nfs-lt` (Latest)
  - VPC: opencart-nfs-vpc
  - Subnets: opencart-nfs-app-a, opencart-nfs-app-b
  - Load balancer: Attach to opencart-nfs-tg
  - Health checks: ELB enabled, Grace period: 300s
  - Group size:
    - Desired: 1
    - Min: 1
    - Max: 2

- [ ] **⚠️ ÖNEMLİ: Scaling Policy oluşturuldu** (Bu adımı atlamayın!):
  - ☑ Target tracking scaling policy
  - Policy name: `opencart-cpu-scaling-policy`
  - Metric: Average CPU utilization
  - Target value: **70**
  - Warmup: 300 seconds
  - ☐ Disable scale-in (işaretsiz - scale-in açık olsun)

- [ ] **Alternatif:** ASG'den sonra CLI ile scaling policy oluştur:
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
    --region us-east-2
  ```

- [ ] ASG oluşturuldu ve scaling policy aktif
- [ ] Instance başlatılıyor...

---

### 🎯 Faz 10: Kurulum Doğrulama (10 dakika)

#### 10.1 Instance Durumu

- [ ] App instance **Running** durumda
- [ ] Target group'ta instance **Healthy**
- [ ] 5-8 dakika bekle (user data tamamlansın)

#### 10.2 Logları Kontrol (Opsiyonel)

Bastion → App instance'a SSH:

```bash
ssh -i ~/ec2_ssh_key.pem ec2-user@<APP_PRIVATE_IP>
sudo tail -f /var/log/user-data.log
sudo tail -f /var/log/opencart-install.log
```

Bekle:
- [ ] `✓ OpenCart hazır!` mesajı görüldü

#### 10.3 OpenCart Erişimi

- [ ] Tarayıcıda ALB DNS açıldı: `http://<ALB_DNS>/`
- [ ] OpenCart anasayfası göründü
- [ ] Admin panel açıldı: `http://<ALB_DNS>/admin/`
- [ ] Admin girişi başarılı:
  - Username: `admin`
  - Password: `Admin123!`

---

### ✅ Final Kontroller

- [ ] OpenCart store çalışıyor
- [ ] Admin panel erişilebilir
- [ ] NFS paylaşımı aktif
- [ ] ALB Health checks **Healthy**
- [ ] Toplam sunucu sayısı: **4** (Bastion + RDS + App x1)

---

## 🎉 Deployment Tamamlandı!

### 📊 Kurulum Özeti

**Toplam Sunucu:**
- 1x Bastion (t3.micro) - NFS Server olarak
- 1x RDS MySQL (db.t3.micro)
- 1-2x App Instance (t3.micro)
= **Toplam: 3-4 sunucu** (5 sunucu limitinin altında ✅)

**Toplam Süre:** ~40-50 dakika

**Erişim URL'leri:**
- Store: `http://<ALB_DNS>/`
- Admin: `http://<ALB_DNS>/admin/`

**Admin Kimlik Bilgileri:**
- Username: `admin`
- Password: `Admin123!`

---

## 🚨 Yaygın Sorunlar ve Çözümler

### Sorun 1: Target Unhealthy

**Kontrol:**
```bash
# App instance'da
sudo systemctl status httpd
df -h | grep nfs
curl localhost
```

**Çözüm:**
- Apache çalışmıyorsa: `sudo systemctl restart httpd`
- NFS mount yoksa: `sudo mount -t nfs <BASTION_IP>:/nfs/opencart /mnt/nfs/opencart`

### Sorun 2: NFS Mount Başarısız

**Kontrol:**
```bash
# Bastion'da
sudo systemctl status nfs-server
sudo exportfs -v

# App instance'da
showmount -e <BASTION_IP>
```

**Çözüm:**
- NFS servisi kapalıysa: `sudo systemctl start nfs-server`
- Security group port 2049 kapalıysa: SG'yi düzelt

### Sorun 3: OpenCart Kurulmadı

**Kontrol:**
```bash
# App instance'da
ls -la /mnt/nfs/opencart/
cat /var/log/opencart-install.log
```

**Çözüm:**
- Manuel kurulum:
```bash
cd /mnt/nfs/opencart
php install/cli_install.php install \
  --db_hostname "<RDS_ENDPOINT>" \
  --db_username "admin" \
  --db_password "Admin123456" \
  --db_database "opencart" \
  --db_driver mysqli \
  --db_prefix oc_ \
  --username "admin" \
  --password "Admin123!" \
  --email "admin@example.com" \
  --http_server "http://<ALB_DNS>/"
```

---

## 🗑️ Temizlik (Cleanup)

Tüm kaynakları silmek için sırayla:

1. [ ] Auto Scaling Group sil
2. [ ] Launch Template sil
3. [ ] Load Balancer sil
4. [ ] Target Group sil
5. [ ] Bastion instance terminate
6. [ ] RDS instance sil (snapshot atla)
7. [ ] DB subnet group sil
8. [ ] NAT Gateway sil
9. [ ] Elastic IP'leri release
10. [ ] Route tables sil (custom olanlar)
11. [ ] Subnet'leri sil
12. [ ] Security Groups sil
13. [ ] Internet Gateway detach & sil
14. [ ] VPC sil
15. [ ] IAM role sil
16. [ ] Key pair sil

---

**Başarılar! 🚀**
