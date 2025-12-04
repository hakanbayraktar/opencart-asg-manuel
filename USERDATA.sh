#!/bin/bash
set -euo pipefail

exec > >(tee -a /var/log/user-data.log)
exec 2>&1
echo "=== OpenCart Kurulum: $(date) ==="

# DEĞİŞKENLER
NFS_SERVER_IP="10.0.1.154"
RDS_ENDPOINT="opencart-nfs-mysqladmin123456.c2tmsk8a8e60.us-east-1.rds.amazonaws.com"
ALB_DNS="opencart-nfs-alb-826157960.us-east-1.elb.amazonaws.com"
DB_USER="admin"
DB_PASS="Admin123456"
DB_NAME="opencart"
ADMIN_USER="admin"
ADMIN_PASS="Admin123456"
ADMIN_EMAIL="admin@example.com"
OPENCART_VER="4.0.2.3"

echo "Değişkenler OK"

# Paketler (UPDATE YOK!)
echo "Paketler kuruluyor..."
dnf install -y nfs-utils httpd php php-fpm php-mysqlnd php-gd php-xml php-mbstring php-zip php-cli php-curl php-intl unzip wget mariadb105

# NFS client
echo "NFS client başlatılıyor..."
systemctl enable --now rpcbind
systemctl enable --now nfs-client.target

# NFS mount
echo "NFS mount: ${NFS_SERVER_IP}:/nfs/opencart"
mkdir -p /mnt/nfs/opencart
echo "${NFS_SERVER_IP}:/nfs/opencart /mnt/nfs/opencart nfs defaults,_netdev 0 0" >> /etc/fstab
mount -t nfs ${NFS_SERVER_IP}:/nfs/opencart /mnt/nfs/opencart

if mountpoint -q /mnt/nfs/opencart; then
  echo "✅ NFS mount OK"
else
  echo "❌ NFS mount FAIL"
  exit 1
fi

# SELinux: allow httpd to read content over NFS
if command -v setsebool >/dev/null 2>&1; then
  echo "SELinux ayarlanıyor (httpd_use_nfs)..."
  setsebool -P httpd_use_nfs 1
fi

# OpenCart indir (yoksa)
if [[ ! -f /mnt/nfs/opencart/config.php ]]; then
  echo "OpenCart indiriliyor..."
  cd /tmp
  wget -q https://github.com/opencart/opencart/releases/download/${OPENCART_VER}/opencart-${OPENCART_VER}.zip
  unzip -q opencart-${OPENCART_VER}.zip
  cp -r opencart-${OPENCART_VER}/upload/. /mnt/nfs/opencart/
  chown -R apache:apache /mnt/nfs/opencart
  chmod -R 755 /mnt/nfs/opencart
  chmod -R 777 /mnt/nfs/opencart/system/storage/ /mnt/nfs/opencart/image/

  cat > /mnt/nfs/opencart/config.php << CONFIGEOF
<?php
define('HTTP_SERVER', 'http://${ALB_DNS}/');
define('HTTPS_SERVER', 'http://${ALB_DNS}/');
define('APPLICATION', 'Catalog');
define('DIR_APPLICATION', '/mnt/nfs/opencart/catalog/');
define('DIR_SYSTEM', '/mnt/nfs/opencart/system/');
define('DIR_EXTENSION', '/mnt/nfs/opencart/extension/');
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
define('DB_HOSTNAME', '${RDS_ENDPOINT}');
define('DB_USERNAME', '${DB_USER}');
define('DB_PASSWORD', '${DB_PASS}');
define('DB_DATABASE', '${DB_NAME}');
define('DB_PORT', '3306');
define('DB_PREFIX', 'oc_');
CONFIGEOF

  cat > /mnt/nfs/opencart/admin/config.php << CONFIGEOF
<?php
define('HTTP_SERVER', 'http://${ALB_DNS}/admin/');
define('HTTP_CATALOG', 'http://${ALB_DNS}/');
define('HTTPS_SERVER', 'http://${ALB_DNS}/admin/');
define('HTTPS_CATALOG', 'http://${ALB_DNS}/');
define('APPLICATION', 'Admin');
define('DIR_APPLICATION', '/mnt/nfs/opencart/admin/');
define('DIR_SYSTEM', '/mnt/nfs/opencart/system/');
define('DIR_EXTENSION', '/mnt/nfs/opencart/extension/');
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
define('DB_HOSTNAME', '${RDS_ENDPOINT}');
define('DB_USERNAME', '${DB_USER}');
define('DB_PASSWORD', '${DB_PASS}');
define('DB_DATABASE', '${DB_NAME}');
define('DB_PORT', '3306');
define('DB_PREFIX', 'oc_');
define('OPENCART_SERVER', 'https://www.opencart.com/');
CONFIGEOF

  echo "✅ OpenCart dosyaları hazır"
fi

# Apache
cat > /etc/httpd/conf.d/opencart.conf << 'APACHEEOF'
<VirtualHost *:80>
    DocumentRoot /mnt/nfs/opencart
    <Directory /mnt/nfs/opencart>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>
</VirtualHost>
APACHEEOF

cat > /etc/php.d/99-opencart.ini << 'PHPEOF'
upload_max_filesize = 32M
post_max_size = 32M
max_execution_time = 300
memory_limit = 256M
PHPEOF

systemctl enable --now httpd php-fpm
echo "✅ Apache çalışıyor"

# OpenCart CLI kurulum
if [[ -d /mnt/nfs/opencart/install && ! -f /mnt/nfs/opencart/.installed ]]; then
  echo "OpenCart CLI kurulum başlıyor..."
  cd /mnt/nfs/opencart
  php install/cli_install.php install \
    --db_hostname "$RDS_ENDPOINT" \
    --db_username "$DB_USER" \
    --db_password "$DB_PASS" \
    --db_database "$DB_NAME" \
    --db_driver mysqli \
    --db_prefix oc_ \
    --username "$ADMIN_USER" \
    --password "$ADMIN_PASS" \
    --email "$ADMIN_EMAIL" \
    --http_server "http://${ALB_DNS}/"
  
  if [[ $? -eq 0 ]]; then
    rm -rf install
    touch .installed
    echo "✅ OpenCart kurulum tamamlandı!"
  fi
fi

echo "=== TAMAMLANDI: $(date) ==="
