#!/bin/bash
set -e

INPUT="$*"

SCRIPT_DIR=$(cd "$(dirname "$0")"; pwd)

source $SCRIPT_DIR/lib/parser.sh "$INPUT"

eval $(bash $SCRIPT_DIR/lib/parser.sh "$INPUT")

echo "====== 参数解析结果 ======"
echo "HOSTS=$HOSTS"
echo "MODE=$MODE"
echo "DB_PORT=$DB_PORT"
echo "DB_USER=$DB_USER"

# 如果没识别到IP，进入交互模式
if [ -z "$HOSTS" ]; then
    read -p "请输入目标主机IP: " HOSTS
fi

read -s -p "请输入root密码: " ROOT_PASS
echo

IFS=',' read -ra HOST_LIST <<< "$HOSTS"

for HOST in "${HOST_LIST[@]}"
do
    echo "===== 巡检 $HOST ====="

    sshpass -p "$ROOT_PASS" ssh -o StrictHostKeyChecking=no root@$HOST "
        export DB_PORT=$DB_PORT
        export DB_USER=$DB_USER
        bash /tmp/g100_check.sh $MODE
    "
done
