#!/bin/bash
# ASG Hızlı Yenileme Script
# Launch template değiştiğinde veya sunucuları yenilemek istediğinizde kullanın

set -euo pipefail

REGION="${REGION:-us-east-1}"
ASG_NAME="opencart-nfs-asg"
TEMPLATE_NAME="opencart-nfs-lt"

# Renkli çıktı
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo "========================================"
echo "  ASG HIZLI YENİLEME SCRİPTİ"
echo "========================================"
echo ""

# 1. ASG mevcut durumunu göster
echo -e "${BLUE}1. Mevcut ASG Durumu:${NC}"
aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names $ASG_NAME \
  --region $REGION \
  --query 'AutoScalingGroups[0].[MinSize,DesiredCapacity,MaxSize,LaunchTemplate.Version]' \
  --output table

CURRENT_DESIRED=$(aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names $ASG_NAME \
  --region $REGION \
  --query 'AutoScalingGroups[0].DesiredCapacity' \
  --output text)

echo ""

# 2. Launch template son versiyona güncelle
echo -e "${BLUE}2. Launch Template Son Versiyona Güncelleniyor...${NC}"

TEMPLATE_ID=$(aws ec2 describe-launch-templates \
  --region $REGION \
  --filters "Name=launch-template-name,Values=$TEMPLATE_NAME" \
  --query 'LaunchTemplates[0].LaunchTemplateId' \
  --output text)

LATEST_VERSION=$(aws ec2 describe-launch-templates \
  --region $REGION \
  --launch-template-ids $TEMPLATE_ID \
  --query 'LaunchTemplates[0].LatestVersionNumber' \
  --output text)

echo "Template ID: $TEMPLATE_ID"
echo "Latest Version: $LATEST_VERSION"

# ASG'yi $Latest versiyonunu kullanacak şekilde güncelle
aws autoscaling update-auto-scaling-group \
  --auto-scaling-group-name $ASG_NAME \
  --region $REGION \
  --launch-template LaunchTemplateId=$TEMPLATE_ID,Version='$Latest'

echo -e "${GREEN}✓ ASG artık en son template versiyonunu kullanacak${NC}"
echo ""

# 3. Grace period ve cooldown'u hızlandır
echo -e "${BLUE}3. ASG Ayarları Optimize Ediliyor (Hızlı Başlatma)...${NC}"

aws autoscaling update-auto-scaling-group \
  --auto-scaling-group-name $ASG_NAME \
  --region $REGION \
  --health-check-grace-period 60 \
  --default-cooldown 60

echo -e "${GREEN}✓ Health check grace period: 60 saniye${NC}"
echo -e "${GREEN}✓ Default cooldown: 60 saniye${NC}"
echo ""

# 4. Mevcut instance'ları terminate et
echo -e "${BLUE}4. Mevcut Instance'lar Terminate Ediliyor...${NC}"

# ÖNCE min-size'ı 0'a çek (yoksa desired 0 yapamayız)
echo "Min size 0'a ayarlanıyor..."
aws autoscaling update-auto-scaling-group \
  --auto-scaling-group-name $ASG_NAME \
  --region $REGION \
  --min-size 0

# ŞİMDİ desired 0 yapabiliriz
aws autoscaling set-desired-capacity \
  --auto-scaling-group-name $ASG_NAME \
  --desired-capacity 0 \
  --region $REGION

echo -e "${YELLOW}⏳ Instance'ların terminate olması bekleniyor (30 saniye)...${NC}"
sleep 30

echo ""

# 5. Yeni instance'ları başlat
echo -e "${BLUE}5. Yeni Instance'lar Başlatılıyor...${NC}"

# Desired capacity'yi eski değerine çek (veya 1'e ayarla)
TARGET_CAPACITY=${CURRENT_DESIRED:-1}
if [[ "$TARGET_CAPACITY" -lt 1 ]]; then
  TARGET_CAPACITY=1
fi

# Min-size'ı geri 1'e çek ve desired capacity ayarla
echo "Min size ve desired capacity geri ayarlanıyor..."
aws autoscaling update-auto-scaling-group \
  --auto-scaling-group-name $ASG_NAME \
  --region $REGION \
  --min-size 1 \
  --desired-capacity $TARGET_CAPACITY

echo -e "${GREEN}✓ $TARGET_CAPACITY instance başlatıldı (min-size: 1)${NC}"
echo ""

# 6. Yeni instance bilgilerini göster
echo -e "${BLUE}6. Yeni Instance Durumu (10 saniye bekle)...${NC}"
sleep 10

aws autoscaling describe-auto-scaling-instances \
  --region $REGION \
  --query "AutoScalingInstances[?AutoScalingGroupName=='$ASG_NAME'].[InstanceId,HealthStatus,LifecycleState,AvailabilityZone]" \
  --output table

echo ""

# 7. Instance private IP'sini al
INSTANCE_IP=$(aws ec2 describe-instances \
  --region $REGION \
  --filters "Name=tag:aws:autoscaling:groupName,Values=$ASG_NAME" \
            "Name=instance-state-name,Values=running,pending" \
  --query 'Reservations[0].Instances[0].PrivateIpAddress' \
  --output text 2>/dev/null || echo "")

if [[ -n "$INSTANCE_IP" && "$INSTANCE_IP" != "None" ]]; then
  echo -e "${GREEN}✓ Yeni Instance Private IP: $INSTANCE_IP${NC}"
  echo ""
  echo -e "${YELLOW}User data logunu izlemek için:${NC}"
  echo "  ssh -i ~/ec2_ssh_key.pem ec2-user@$INSTANCE_IP"
  echo "  sudo tail -f /var/log/user-data.log"
else
  echo -e "${YELLOW}⏳ Instance henüz başlatılıyor, IP alamadık. Birkaç saniye sonra tekrar deneyin.${NC}"
fi

echo ""
echo "========================================"
echo -e "${GREEN}✅ TAMAMLANDI!${NC}"
echo "========================================"
echo ""
echo "Sonraki adımlar:"
echo "  1. User data script'in çalışmasını bekleyin (5-8 dakika)"
echo "  2. Target group health check'i kontrol edin"
echo "  3. ALB DNS'den uygulamaya erişin"
echo ""
echo "ASG durumunu izlemek için:"
echo "  watch -n 10 'aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names $ASG_NAME --region $REGION --query \"AutoScalingGroups[0].[DesiredCapacity,length(Instances)]\" --output table'"
echo ""
