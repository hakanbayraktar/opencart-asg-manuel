# 🗂️ Manuel OpenCart Kurulumu - NFS Sunucu ile

> AWS Console üzerinden adım adım kurulum - NFS sunucu kullanarak (Türkçe)

[← Ana README'ye Dön](../README.md)

---

## 📋 Genel Bakış

Bu kurulum yöntemi OpenCart'ı AWS üzerinde **NFS sunucu** kullanarak manuel olarak nasıl deploy edeceğinizi öğretir. Bastion host'u aynı zamanda NFS sunucusu olarak kullanır.

**Depolama:** NFS Server (Bastion host üzerinde) - manuel, düşük maliyet
**Uygun Olduğu Ortamlar:** Lab ortamları, AWS Academy, sunucu limiti olan projeler

---

## 📚 Dokümantasyon

### 🇹🇷 Türkçe Rehberler:

1. **[MANUEL_NFS_KURULUM_REHBERI.md](./MANUEL_NFS_KURULUM_REHBERI.md)** - Ana kurulum rehberi
2. **[DEPLOYMENT_CHECKLIST_NFS.md](./DEPLOYMENT_CHECKLIST_NFS.md)** - Adım adım kontrol listesi

### 🛠️ Yardımcı Dosyalar:

- `launch-template-userdata-nfs-FINAL.sh` - Launch Template için user data script (tüm düzeltmelerle)
- `asg-debug.sh` - ASG ve scaling problemlerini debug etmek için script

---

## 🏗️ Mimari

```
Internet
    │
    ├─── Application Load Balancer (Genel)
    │         │
    │         ├─── Auto Scaling Group (opencart-nfs-asg)
    │         │      ├─── EC2 Instance #1 (Özel Subnet AZ-A)
    │         │      └─── EC2 Instance #2 (Özel Subnet AZ-B)
    │         │
    │         └─── NFS Paylaşımı
    │                └─── /nfs/opencart (Bastion üzerinde)
    │                     └─── /mnt/nfs/opencart (App instance'larda mount)
    │
    ├─── Bastion + NFS Server (Genel Subnet)
    │      Public IP - SSH erişimi + NFS sunucu
    │
    └─── RDS MySQL 8.0 (Özel Subnet, Multi-AZ)
```

---

## ✅ Kurulacak Kaynaklar

### Faz 1-2: Ağ ve Güvenlik
- VPC (DNS desteği ile)
- 2 Public subnet (AZ-A, AZ-B)
- 4 Private subnet (App x2, DB x2)
- Internet Gateway
- NAT Gateway
- Route Table'lar
- 5 Security Group (Bastion, ALB, App, RDS, NFS)

### Faz 3: IAM
- EC2 IAM Role (SSM erişimi)

### Faz 4: Veritabanı
- RDS MySQL 8.0 instance
- Multi-AZ deployment
- DB Subnet Group
- `opencart` database

### Faz 5-6: Bastion + NFS Server
- Bastion Host (public subnet)
- **NFS server kurulumu (Bastion üzerinde)**
- `/nfs/opencart` export dizini
- Security Group port 2049 (NFS)

### Faz 7-8: Load Balancing ve Auto Scaling
- Application Load Balancer
- Target Group
- Launch Template (user data ile)
- Auto Scaling Group (1-2 instance)
- **Scaling Policy** (CPU > %70)

### Faz 9: Uygulama
- OpenCart 4.0.2.3 kurulumu
- Apache web server
- PHP 8.x ve eklentiler
- Otomatik CLI installer

---

## ⏱️ Kurulum Süresi

**Toplam:** ~40-50 dakika

Dağılım:
- Faz 1-3 (Ağ & Güvenlik): ~10 dk
- Faz 4-5 (RDS & Bastion): ~10 dk
- Faz 6 (NFS Server Kurulumu): ~5 dk
- Faz 7-8 (ALB & ASG): ~10 dk
- Faz 9-10 (OpenCart Kurulum): ~10 dk

---

## 🎯 Ön Gereksinimler

- AWS Hesabı (Console erişimi)
- Temel AWS bilgisi:
  - VPC networking
  - EC2 instances
  - RDS databases
  - Load Balancers
- SSH client (Bastion erişimi için)
- Text editor (user data script için)
- **NFS ve Linux temel bilgisi** (faydalı)

---

## 🚀 Hızlı Başlangıç

### 1. Rehberi Seç

**Detaylı kurulum:**
```
Aç: MANUEL_NFS_KURULUM_REHBERI.md
Faz 1-12'yi takip et
```

**Hızlı kontrol listesi:**
```
Aç: DEPLOYMENT_CHECKLIST_NFS.md
Her maddeyi işaretle
```

### 2. Bilgileri Hazırla

Başlamadan önce:
- AWS Region: `us-east-1` veya `us-east-2`
- Proje etiketi: `opencart-nfs`
- Güçlü şifreler:
  - RDS master: `WebAdmin123!`
  - OpenCart admin: `WebAdmin123!`

### 3. Rehberi Takip Et

Her iki rehber de içerir:
- ✅ Adım adım talimatlar
- ✅ AWS Console ekran görüntüleri
- ✅ Yapılandırma örnekleri
- ✅ Kopyala-yapıştır komutlar
- ✅ Troubleshooting ipuçları

---

## 📊 NFS Server Özellikleri

### Bastion + NFS Server

**Avantajlar:**
- ✅ EFS maliyetinden tasarruf (~$20/ay)
- ✅ Sunucu sayısına dahil değil (Bastion zaten var)
- ✅ Basit kurulum
- ✅ Tam kontrol

**Dezavantajlar:**
- ⚠️ Single-AZ (Bastion çökerse NFS da çöker)
- ⚠️ Manuel yönetim gerekli
- ⚠️ Performans EC2 instance ile sınırlı
- ⚠️ Manuel backup gerekli
- ⚠️ Production için önerilmez

**Kullanım Senaryoları:**
- Lab ortamları
- AWS Academy projeleri
- Sunucu limiti olan projeler (maks 5 sunucu)
- Öğrenme amaçlı deploymentlar
- Bütçe kısıtlı projeler

---

## 🔧 Kritik Konfigürasyonlar

### 1. NFS Server Kurulumu (Bastion'da)

```bash
# NFS sunucu paketi kur
sudo dnf install -y nfs-utils

# Paylaşım dizini oluştur
sudo mkdir -p /nfs/opencart
sudo chmod -R 777 /nfs/opencart
sudo chown -R nobody:nobody /nfs/opencart

# Export ayarları
sudo tee /etc/exports <<'EOF'
/nfs/opencart 172.31.0.0/16(rw,sync,no_root_squash,no_subtree_check)
EOF

# NFS servisi başlat
sudo systemctl enable nfs-server
sudo systemctl start nfs-server
sudo exportfs -ra
```

### 2. Security Group - NFS Port

**ÖNEMLİ:** App instance'ların NFS mount edebilmesi için:

**App Security Group'a ekle:**
- Type: `NFS`
- Port: `2049`
- Source: Bastion Private IP (`172.31.x.x/32`)

### 3. Launch Template User Data

**Kullan:** `launch-template-userdata-nfs-FINAL.sh`

Bu script içerir:
- ✅ Doğru PHP paketleri (Amazon Linux 2023)
- ✅ MySQL client (`mariadb105`)
- ✅ Otomatik database oluşturma
- ✅ NFS mount
- ✅ OpenCart CLI installer
- ✅ Güvenli dosya izinleri
- ✅ Idempotency (`.installed` marker)

### 4. Scaling Policy Oluşturma

**ÖNEMLİ:** ASG oluştururken scaling policy ekle, yoksa scale-out olmaz!

**GUI (AWS Console):**
- ASG Adım 4: Scaling policies
- ☑ Target tracking scaling policy
- Metric: Average CPU utilization
- Target: 70

**CLI (Alternatif):**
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

---

## 🧪 Auto Scaling Test

Kurulumdan sonra scale-out test et:

```bash
# App instance'a SSH (Bastion üzerinden)
ssh -i ~/ec2_ssh_key.pem ec2-user@<APP_PRIVATE_IP>

# Agresif CPU stress test
stress-ng --cpu 0 --cpu-method all --vm 2 --vm-bytes 512M --timeout 300s --metrics-brief

# ASG'yi izle (başka terminal)
watch -n 10 'aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-name opencart-nfs-asg \
  --query "AutoScalingGroups[0].[DesiredCapacity,length(Instances)]"'
```

**Beklenen:** 3-5 dakika içinde Desired Capacity 1 → 2'ye çıkar.

---

## 💰 Maliyet Tahmini

### Aylık AWS Maliyetleri (us-east-2)

| Bileşen | Maliyet |
|---------|---------|
| EC2 Instances (t3.micro x2) | $15 |
| Bastion + NFS (t3.micro) | $7.50 |
| RDS MySQL (db.t3.micro) | $15 |
| **NFS Storage (EBS 20GB)** | **$2** |
| ALB | $16 |
| NAT Gateway | $32 |
| Data Transfer | $5-10 |
| **Toplam** | **~$92-105/ay** |

**EFS ile karşılaştırma:** ~$30 tasarruf (EFS $30/ay vs NFS $2/ay)

**Free Tier:** İlk 12 ay maliyetler düşer.

---

## 🗑️ Temizlik

**Tam temizlik sırası:**

1. Auto Scaling Group sil
2. Launch Template sil
3. Load Balancer sil
4. Target Group sil
5. Bastion instance terminate et (NFS sunucu da kapanır)
6. RDS instance sil (snapshot atla)
7. DB Subnet Group sil
8. NAT Gateway sil (5 dk bekle)
9. Elastic IP'leri release et
10. Route Table'ları sil
11. Subnet'leri sil
12. Internet Gateway'i ayır ve sil
13. Security Groups sil
14. VPC sil
15. IAM role sil
16. SSH key pair sil

**Detaylı temizlik:** Rehberde "Temizlik" bölümüne bakın.

---

## 🆚 EFS vs NFS Karşılaştırması

| Özellik | NFS (Bu Yöntem) | EFS (Diğer Yöntem) |
|---------|-----------------|---------------------|
| **Yönetim** | Manuel (sen yönetirsin) | AWS yönetir |
| **Yüksek Erişilebilirlik** | ❌ Single-AZ | ✅ Multi-AZ otomatik |
| **Ölçeklenebilirlik** | ⚠️ Manuel (disk ekle) | ✅ Otomatik |
| **Performans** | EC2 instance sınırlı | Yüksek, tutarlı |
| **Backup** | ❌ Manuel | ✅ Otomatik |
| **Maliyet** | ~$10/ay (EC2+EBS) | ~$30/ay (100GB) |
| **Production Hazır** | ⚠️ Sadece lab | ✅ Evet |
| **Sunucu Sayısı** | 1 sunucu sayılır | Sayılmaz |

**NFS Kullan:**
- ✅ Lab/öğrenme ortamları
- ✅ Sunucu limiti var
- ✅ Düşük bütçe
- ✅ Küçük dosya boyutları (<50GB)

**EFS Kullan:**
- ✅ Production deploymentlar
- ✅ Yüksek erişilebilirlik gerekli
- ✅ Büyük dosya boyutları
- ✅ Otomatik ölçekleme gerekli

---

## 🔗 İlgili Kaynaklar

- [← Ana README](../README.md)
- [Otomatik Deployment](../automated/)
- [Manuel EFS Deployment](../manual-efs/)
- [Troubleshooting Rehberi](../docs/TROUBLESHOOTING.md)
- [Proje Teknik Özeti](../docs/PROJECT_SUMMARY.md)

---

## 🔧 Troubleshooting

### NFS Mount Edilmiyor

**Kontrol:**
```bash
# Bastion'da NFS servis durumu
sudo systemctl status nfs-server
sudo exportfs -v

# App instance'da
showmount -e <BASTION_PRIVATE_IP>
```

**Çözüm:** [TROUBLESHOOTING.md](../docs/TROUBLESHOOTING.md#nfs-mount-sorunları)

### Scaling Policy Yok

**Belirti:** CPU %100 ama scale-out olmuyor

**Çözüm:** Yukarıdaki CLI komutu ile scaling policy oluştur

**Detay:** [TROUBLESHOOTING.md](../docs/TROUBLESHOOTING.md#sorun-1-scaling-policy-yok)

### Database Bağlantı Hatası

**Kontrol:**
```bash
mysql -h <RDS_ENDPOINT> -u admin -pWebAdmin123!
SHOW DATABASES;
```

**Eksik:** `opencart` database'i

**Çözüm:**
```sql
CREATE DATABASE IF NOT EXISTS opencart CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
```

---

## 🎓 Öğrenme Çıktıları

Bu kurulumu tamamladıktan sonra anlayacaksınız:

✅ AWS VPC mimarisi (subnet, route table, NAT)
✅ Security Groups ve ağ segmentasyonu
✅ NFS sunucu kurulumu ve yapılandırması
✅ RDS MySQL kurulumu
✅ Application Load Balancer ve health check'ler
✅ Auto Scaling Groups ve scaling policies
✅ Launch Templates ve user data
✅ IAM roller
✅ Bastion host ile güvenli erişim
✅ OpenCart kurulumu ve yapılandırması
✅ Multi-AZ deployment

---

**Başlamaya hazır mısın? Yukarıdan rehberi seç ve başla! 🚀**
