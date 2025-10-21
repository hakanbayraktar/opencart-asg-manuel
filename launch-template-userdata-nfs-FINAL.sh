#!/bin/bash
set -euo pipefail

exec > >(tee -a /var/log/user-data.log)
exec 2>&1
echo "=== OpenCart User Data Script Başladı: $(date) ==="

# ====================================================================
# DEĞİŞKENLER - BUNLARI KENDİ DEĞERLERİNLE DEĞİŞTİR!
# ====================================================================
NFS_SERVER="172.31.7.160"              # Bastion Private IP
DB_HOST="database-1.cn0okiuuugvj.us-east-2.rds.amazonaws.com"  # RDS Endpoint
DB_NAME="opencart"
DB_USER="admin"                         # RDS Master Username
DB_PASS="WebAdmin123!"                  # RDS Master Password
ADMIN_USER="admin"                      # OpenCart Admin Username
ADMIN_PASS="WebAdmin123!"               # OpenCart Admin Password
ADMIN_EMAIL="admin@example.com"
ALB_DNS="opencart-alb-969442283.us-east-2.elb.amazonaws.com"  # ALB DNS
OPENCART_VER="4.0.2.3"
# ====================================================================

# Sistemi güncelle
dnf update -y

# DOĞRU PHP PAKETLERİNİ VE MYSQL CLIENT KURU!
dnf install -y nfs-utils httpd php php-fpm php-mysqlnd php-gd \
  php-xml php-mbstring php-zip php-cli unzip wget mariadb105

# NFS mount et
mkdir -p /mnt/nfs/opencart
echo "${NFS_SERVER}:/nfs/opencart /mnt/nfs/opencart nfs defaults,_netdev 0 0" >> /etc/fstab
mount -t nfs ${NFS_SERVER}:/nfs/opencart /mnt/nfs/opencart

# OpenCart kurulumu (sadece .installed marker yoksa)
if [[ ! -f /mnt/nfs/opencart/.installed ]]; then
  echo "OpenCart kurulumu başlatılıyor..."

  # Database oluştur (yoksa) - KRITIK!
  echo "Database oluşturuluyor..."
  mysql -h "${DB_HOST}" -u "${DB_USER}" -p"${DB_PASS}" \
    -e "CREATE DATABASE IF NOT EXISTS ${DB_NAME} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" \
    2>/dev/null || echo "Database zaten var veya oluşturulamadı"

  # OpenCart dosyalarını indir (sadece config.php yoksa)
  if [[ ! -f /mnt/nfs/opencart/config.php ]]; then
    echo "OpenCart ${OPENCART_VER} indiriliyor..."
    cd /tmp
    wget -q "https://github.com/opencart/opencart/releases/download/${OPENCART_VER}/opencart-${OPENCART_VER}.zip"
    unzip -q "opencart-${OPENCART_VER}.zip"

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

    # Config dosyalarını yazılabilir yap (CLI installer için)
    chmod 666 /mnt/nfs/opencart/config.php
    chmod 666 /mnt/nfs/opencart/admin/config.php

    echo "OpenCart dosyaları NFS'de hazırlandı"
  fi
fi

# Apache yapılandır
cat > /etc/httpd/conf.d/opencart.conf <<'APACHEEOF'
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
APACHEEOF

# PHP ayarları
cat > /etc/php.d/99-opencart.ini <<'PHPEOF'
upload_max_filesize = 32M
post_max_size = 32M
max_execution_time = 300
max_input_time = 300
memory_limit = 256M
session.gc_maxlifetime = 3600
PHPEOF

# Servisleri başlat
systemctl enable httpd php-fpm
systemctl restart php-fpm
systemctl restart httpd

# OpenCart CLI kurulumu (sadece install dizini varsa ve .installed yoksa)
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
    echo "✓ OpenCart kurulumu başarılı!"
    rm -rf /mnt/nfs/opencart/install
    chmod 644 /mnt/nfs/opencart/config.php
    chmod 644 /mnt/nfs/opencart/admin/config.php
    touch /mnt/nfs/opencart/.installed
    echo "Kurulum tamamlandı: $(date)" > /mnt/nfs/opencart/.installed
    echo "✓ OpenCart hazır! Erişim: http://${ALB_DNS}/"
  else
    echo "⚠ OpenCart CLI kurulumu başarısız oldu"
    echo "⚠ Apache çalışıyor, manuel kurulum yapabilirsiniz"
  fi
else
  echo "OpenCart zaten kurulu veya install dizini bulunamadı"
fi

echo "=== OpenCart User Data Script Tamamlandı: $(date) ==="
