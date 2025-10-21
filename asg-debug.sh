#!/bin/bash
# ASG Scale-Out Debug Script

REGION="us-east-2"
ASG_NAME="opencart-nfs-asg"

echo "=== ASG Scale-Out Debug Check ==="
echo ""

echo "1. ASG Current State:"
aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names $ASG_NAME \
  --region $REGION \
  --query 'AutoScalingGroups[0].[DesiredCapacity,MinSize,MaxSize,length(Instances)]' \
  --output table

echo ""
echo "2. Instance Health Status:"
aws autoscaling describe-auto-scaling-instances \
  --region $REGION \
  --query "AutoScalingInstances[?AutoScalingGroupName=='$ASG_NAME'].[InstanceId,HealthStatus,LifecycleState,AvailabilityZone]" \
  --output table

echo ""
echo "3. Scaling Policies:"
aws autoscaling describe-policies \
  --auto-scaling-group-name $ASG_NAME \
  --region $REGION \
  --query 'ScalingPolicies[*].[PolicyName,PolicyType,TargetTrackingConfiguration.TargetValue,Enabled]' \
  --output table

echo ""
echo "4. CloudWatch Alarms (son 10):"
aws cloudwatch describe-alarms \
  --region $REGION \
  --query 'MetricAlarms[?contains(AlarmName, `TargetTracking`) == `true`].[AlarmName,StateValue,StateReason]' \
  --output table | head -20

echo ""
echo "5. Son 10 dakika CPU kullanımı:"
# macOS compatible date command
START_TIME=$(date -u -v-10M +%Y-%m-%dT%H:%M:%S)
END_TIME=$(date -u +%Y-%m-%dT%H:%M:%S)
aws cloudwatch get-metric-statistics \
  --namespace AWS/EC2 \
  --metric-name CPUUtilization \
  --dimensions Name=AutoScalingGroupName,Value=$ASG_NAME \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Average Maximum \
  --region $REGION \
  --query 'sort_by(Datapoints, &Timestamp)[-10:].[Timestamp,Average,Maximum]' \
  --output table

echo ""
echo "6. Scaling Activities (son 5):"
aws autoscaling describe-scaling-activities \
  --auto-scaling-group-name $ASG_NAME \
  --max-records 5 \
  --region $REGION \
  --query 'Activities[*].[StartTime,Description,StatusCode,Cause]' \
  --output table

echo ""
echo "=== Olası Sorunlar ==="
echo ""
echo "Kontrol Et:"
echo "  - CPU Average/Maximum %70'in üzerinde mi?"
echo "  - CloudWatch Alarm ALARM durumunda mı?"
echo "  - Scaling Policy Enabled mi?"
echo "  - Max capacity (2) doldu mu?"
echo "  - Instance healthy mi?"
echo ""
