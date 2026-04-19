#!/bin/bash

INPUT="$1"

# 提取IP（支持多个）
HOSTS=$(echo "$INPUT" | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | paste -sd "," -)

# 提取模式
if echo "$INPUT" | grep -qi "os"; then
  MODE="os"
elif echo "$INPUT" | grep -qi "db"; then
  MODE="db"
else
  MODE="all"
fi

# 提取端口
DB_PORT=$(echo "$INPUT" | grep -oE '端口[0-9]+' | grep -oE '[0-9]+')

# 提取用户
DB_USER=$(echo "$INPUT" | grep -oE '用户[a-zA-Z0-9_]+' | sed 's/用户//')

# 默认值
DB_PORT=${DB_PORT:-5432}
DB_USER=${DB_USER:-omm}

echo "HOSTS=$HOSTS"
echo "MODE=$MODE"
echo "DB_PORT=$DB_PORT"
echo "DB_USER=$DB_USER"
