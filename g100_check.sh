#!/bin/bash
############################################
# 新增：巡检模式控制
############################################
MODE="all"

if [ ! -z "$1" ]; then
    if [[ "$1" == "os" || "$1" == "db" || "$1" == "all" ]]; then
        MODE=$1
    else
        echo "参数错误: $1"
        echo "用法: $0 [os|db|all]"
        exit 1
    fi
fi

# 说明：
# Autor: DQK、HJQ、WZL
# 本脚本建议使用root用户执行本脚本，如: bash g100_check_v1_0327.sh -r(开启高风险检查), 非root权限用户执行脚本，部分会报permission denid错误
# 巡检用户建议使用管理员或vbadmin用户，普通用户缺少权限会导致查询不到部分数据
# 需要配置好以下“#配置自定义参数部分#”
# 巡检执行后，会生成两类文件，1：查询结果文件 ，生成的查询结果在默认在/tmp/${myhostname}_${mydate}目录下，2、生成的HTML文件，结果在为配置的file_output参数文件


############### ↓配置自定义参数部分↓ ##############
export PGHOST=127.0.0.1
export PGPORT=5432
export PGUSER=vbadmin
export PGPASSWORD=Vbase@admin
export PGDATABASE=vastbase

export PGDATA=/data/vastdata
export GAUSSHOME=/home/vastbase/vasthome
export PATH=$GAUSSHOME/bin:$PATH:.

# 备份目录，如检查vb_probackup工具备份情况则需用到
export BACKUP_DIR=/data/backup

# 数据库的OS用户
DB_USER=vastbase

############### ↑配置自定义参数部分↑ ##############
#高风险检查项开关
risk_enable=false

RED='\033[0;31m'
GREEN='\033[1;32m'
YELLOW='\033[0;33m'
NC='\033[0m'


#说明
function usage(){
  echo "使用方法: $0 [选项]"
  echo "选项:"
  echo "  -h, --help     显示帮助信息"
  echo "  -r, --risk   开启高风险项检查"
  exit 0
}


while [[ $# -gt 0 ]]; do
	case "$1" in
		-r|--risk)
		risk_enable=true
		shift
		;;
		-h|--help)
		usage
		;;
		*)
		echo "未知参数: $1"
		exit 1
		;;
	esac
done



# 创建结果集目录
mydate=`date "+%m%d_%H%M%S"`
# 当前机器IP地址
myip=`hostname -I |awk '{print $1}'`
myhostname=`hostname`
result_dir=/tmp/VBcheck_${myhostname}_$mydate
mkdir "$result_dir"

# 输出巡检文件
file_output="$result_dir.html"

############## 开始执行巡检，获取操作系统信息 ###############

#检查执行用户
exe_user=`whoami`
echo -e "您当前执行脚本的用户是 ${RED}$exe_user${NC} "
if [[ $exe_user != 'root' ]];then
	echo "使用非root或非root权限用户执行脚本，在查看/var/log/messages日志或执行lsof命令时可能报权限错误"
fi

if [[ "$exe_user" == 'root' ]]; then
	LD_LIBRARY_PATH=$(su - "${DB_USER}" -c "source ~/.bashrc;echo \$LD_LIBRARY_PATH")
	export LD_LIBRARY_PATH="${LD_LIBRARY_PATH}"
elif [[ "${exe_user}" != "${DB_USER}" ]]; then
    echo -e "${RED}当前用户既不为root也不为数据库用户，不进行巡检${NC}"
	exit 1
fi

backup_dir_exist=true
#检查PGDATA、GAUSSHOME和BACKUP_DIR
if [[ -d "$PGDATA/base" ]];then
	if [[ ! -d "$GAUSSHOME/bin" ]];then
		echo -e "${RED}数据库home目录$GAUSSHOME/bin找不到${NC}"
		exit 1
	fi
	if [[ ! -d "$BACKUP_DIR" ]];then
		echo -e "${RED}数据库BACKUP_DIR备份目录不存在或者配置不准确${NC}"
		backup_dir_exist=false
	fi
else
	echo -e "${RED}数据库目录可能不准确,找不到$PGDATA/base目录${NC}"
	exit 1
fi

#检查语言环境

language_env=`echo $LANG`
enus_utf8_lang_env=`echo "$language_env" | grep -i 'en_US.UTF-8' | sed s/[[:space:]]//g`
if [ -z "$enus_utf8_lang_env" ]; then
	export LANG=en_US.UTF-8
fi


#获取内存(MB)
# 检查是否为root用户
if [[ "$exe_user" == "root" ]]; then

    # 尝试使用lshw获取内存信息 --20250106修改

    mem_total=$(lshw -short -C memory |grep "System Memory" |awk -F ' ' '{print$3}' |sed 's/[^0-9]//g' |awk '{print $1 * 1024}' 2>/dev/null)

    # 如果lshw失败，尝试使用dmidecode获取内存信息 --20240126修改
    if [ -z "$mem_total" ]; then
    mem_total=$(dmidecode -t 17 | grep 'Size:.*MB' | awk '{print $2}' | awk '{sum += $1} END {print sum}' 2>/dev/null)
    fi

    # 如果dmidecode失败，则尝试使用dmesg获取内存信息
    if [ -z "$mem_total" ]; then
		mem_total=$(dmesg | grep "System RAM" | awk 'NR==1{split($NF, a, "M"); print int((a[1] + 1023) / 1024) * 1024}' 2>/dev/null)

    fi

    # 如果dmesg也失败，则使用free命令获取内存信息
    if [ -z "$mem_total" ]; then
        mem_total=$(free -m | awk '/Mem:/ {print $2}')
    fi

else
    # 非root用户暂时没找到查询总内存方式，使用dmesg(可能没权限)和free命令
        mem_total=$(dmesg | grep "System RAM" | awk '{split($NF, a, "M"); print a[1]+1}' 2>/dev/null)
    # 如果dmesg失败，则使用free命令获取内存信息
    if [ -z "$mem_total" ]; then
        mem_total=$(free -m | awk '/Mem:/ {print $2}')
    fi
fi

#调试打印
echo -e "环境内存:${mem_total}"


#转KB
mem_total=$(echo "${mem_total}" |awk '{print $1 * 1024}')


passwd_check=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c 'select 1'  2>&1 |tail -n 1)
if echo "$passwd_check" | grep -q "Invalid username/password"; then
	echo -e "${RED}数据库用户密码不正确，请检查配置!${NC}"
	##结束脚本
	exit 1
elif echo "$passwd_check" | grep -q "could not connect to server"; then
	echo -e "${RED}数据库无法连接，请检查配置!${NC}"
	##结束脚本
	exit 1
elif echo "$passwd_check" | grep -q "does not exist"; then
	echo -e "${RED}数据库不存在，请检查配置!${NC}"
	##结束脚本
	exit 1
elif [[ "${passwd_check}" != "1" ]]; then
	echo -e "${RED}发生其他错误!${NC}\nERROR:${passwd_check}\n"
	##结束脚本
	exit 1
fi

if ! grep -E -q "${DB_USER}" /etc/passwd; then
	echo -e "${RED}${DB_USER}用户不存在,请检查脚本配置!${NC}"
	##结束脚本
	exit 1
fi




##基础检查函数
function wDetail() {
	key=`echo "$2" | sed s/[[:space:]]//g`
	echo -e "$1" >>$result_dir/${key}_detail
}

function wResult() {
	result=`echo "$1" | sed s/[[:space:]]//g`
	key=`echo "$2" | sed s/[[:space:]]//g`

	if [[ -e "$result_dir/${key}_result" ]];then
		if [[ $result == "FATAL" ]]; then
			echo "FATAL">$result_dir/${key}_result
		elif [[ $result == "ERROR" ]]; then
			if [[ `grep "FATAL" $result_dir/${key}_result | wc -l` -eq 0 ]]; then
				echo "ERROR">$result_dir/${key}_result
			fi
		elif [[ $result == "WARNING" ]]; then
			if [[ `grep -E "FATAL|ERROR" $result_dir/${key}_result | wc -l` -eq 0 ]]; then
				echo "WARNING">$result_dir/${key}_result
			fi
		elif [[ $result == "NORMAL" ]]; then
			if [[ `grep -E "FATAL|ERROR|WARNING|UNKOWN" $result_dir/${key}_result | wc -l` -eq 0 ]]; then
				echo "NORMAL">$result_dir/${key}_result
			fi
		else
			if [[ `grep -E "FATAL|ERROR|WARNING" $result_dir/${key}_result | wc -l` -eq 0 ]]; then
				echo "UNKOWN">$result_dir/${key}_result
			fi
		fi
	else
		echo $result>$result_dir/${key}_result
	fi
}


function getSQLResult() {
	sql_result=`echo "$1" | grep -v '^$'`
	res_num=`echo "$sql_result"|wc -l`
	if [[ $res_num -gt 3 ]]; then
		result=`echo "$sql_result" | sed '1,2d;$d' | sed s/[[:space:]]//g`
		echo "$result"
	else
		echo ""
	fi
}

cpu_info=''
get_cpu_info() {
	echo -e "#################  CPU架构信息  #################"
	cpu_info=`lscpu`
	wDetail "$cpu_info" cpu_info
}

total_mem_info=''
get_total_mem_info() {
	echo -e "#################  操作系统内存大小信息  #################"
	total_mem_info=`grep MemTotal /proc/meminfo`
	wDetail "$total_mem_info" total_mem_info
}

os_dbuser_expire=''
get_os_dbuser_expire() {
	echo -e "#################  用户过期时间  #################"
	# os_dbuser_expire=$(chage -l $DB_USER | awk '/Password expires/{print $NF}')
	os_dbuser_expire=`chage -l $DB_USER`
	wDetail "$os_dbuser_expire" os_dbuser_expire
}

swappiness=''
kernel_shmall=''
kernel_shmmax=''
get_kernel_para() {
	echo -e "#################  内核参数配置  #################"
	sysctl_info=$(sysctl -a 2>/dev/null)
	swappiness=$(sysctl vm.swappiness | awk '{print $NF}')
	kernel_shmall=$(sysctl kernel.shmall | awk '{print $NF}')
	kernel_shmmax=$(sysctl kernel.shmmax | awk '{print $NF}')
	wDetail "swappiness=$swappiness\nkernel_shmall=$kernel_shmall\nkernel_shmmax=$kernel_shmmax\n\n" kernel_para
	wDetail "sysctl的结果如下：\n$sysctl_info" kernel_para

	# mem_total=`grep MemTotal /proc/meminfo |awk '{print $2}'`

	let "mymem=mem_total/2"

	shmall_length=`echo "$kernel_shmall" |wc -L`
	mymem_length=`echo "$mymem" |wc -L`
	if [ $swappiness -ne 10 ]; then
		if [ $shmall_length -lt $mymem_length ]; then
			wResult "ERROR" kernel_para
		else
			wResult "WARNING" kernel_para
		fi
	else
		if [ $shmall_length -lt $mymem_length ]; then
			wResult "WARNING" kernel_para
		else
			wResult "NORMAL" kernel_para
		fi
	fi
}

resource_limit_count=''
get_resource_limit() {
	echo -e "#################  资源限制配置  #################"
	resource_limit_detail=`grep $DB_USER /etc/security/limits.conf `
	resource_limit_count=`echo "$resource_limit_detail" | wc -l`
	wDetail "`cat /etc/security/limits.conf | grep -v ^# | grep -Ev '^$'`" resource_limits

	if [ $resource_limit_count -eq 0 ];then
		wResult "FATAL" resource_limits
	else
		wResult "NORMAL" resource_limits
	fi
}

selinux=''
enforce=''
get_selinux() {
	echo -e "#################  selinux配置  #################"
	enforce=$(getenforce)
	selinux_dtl=$(awk '/^\w/' /etc/selinux/config)
	selinux_conf=$(echo "${selinux_dtl}" |grep -i '^SELINUX=' |awk -F '=' '{print$2}' |tr '[:upper:]' '[:lower:]')
	wDetail "$selinux_dtl" selinux
	#wDetail "`cat /etc/selinux/config | grep -v ^# | grep -Ev '^$'`" selinux

	if echo "$enforce" | grep -qwi "Disabled"
	then
		if [[ "${selinux_conf}" == "disabled" ]]; then
			wResult "NORMAL" selinux
		else
			wResult "ERROR" selinux
		fi
	else
		if [[ "${selinux_conf}" == "disabled" ]]; then
			# 说明没重启
			wResult "ERROR" selinux
		else
			wResult "FATAL" selinux
		fi
	fi
}

transparent_hugepage_enabled=''
transparent_hugepage_defrag=''
get_transparent_hugepage() {
	echo -e "#################  透明大页配置  #################"
	# transparent_hugepage_enabled=$(grep -Po '(?<=\[)\w+(?=\])' /sys/kernel/mm/transparent_hugepage/enabled)
	# transparent_hugepage_defrag=$(grep -Po '(?<=\[)\w+(?=\])' /sys/kernel/mm/transparent_hugepage/defrag)
	transparent_hugepage_enabled=$(awk -F'[][]' '{print $2}' /sys/kernel/mm/transparent_hugepage/enabled)
	transparent_hugepage_defrag=$(awk -F'[][]' '{print $2}' /sys/kernel/mm/transparent_hugepage/defrag)

	wDetail "transparent_hugepage_enabled\n`cat /sys/kernel/mm/transparent_hugepage/enabled`\n\ntransparent_hugepage_defrag\n`cat /sys/kernel/mm/transparent_hugepage/defrag`" transparent_hugepage


	if [[ $transparent_hugepage_enabled == 'never' ]];then
		if [[ $transparent_hugepage_defrag == 'never' ]];then
			wResult "NORMAL" transparent_hugepage
		else
			wResult "FATAL" transparent_hugepage
		fi
	else
		wResult "FATAL" transparent_hugepage
	fi
}

hugepage=''
get_hugepage() {
	echo -e "#################  标准大页配置  #################"
	hugepage=`grep HugePages_Total /proc/meminfo | awk -F':' '{print $2}' | sed s/[[:space:]]//g`
	wDetail "`cat /proc/meminfo`" hugepage

	if [ $hugepage -eq 0 ];then
		wResult "NORMAL" hugepage
	else
		wResult "FATAL" hugepage
	fi
}

avail_mem_percent=''
get_mem_info() {
	echo -e "#################  内存使用情况  #################"
	# mem_total=`grep MemTotal /proc/meminfo |awk '{ print $2}'`
	avail_mem=`grep MemAvailable /proc/meminfo |awk '{ print $2}'`
	avail_mem_percent=`awk 'BEGIN{printf "%0.2f","'$avail_mem'"/"'$mem_total'"}'`
	wDetail "`free -m`" mem_info

	my_mem=`awk 'BEGIN{print("'$avail_mem_percent'"*100)}'`

	if [ $my_mem -ge 8000 ];then
		wResult "ERROR" mem_info
	elif [ $my_mem -ge 6000 ];then
		wResult "WARNING" mem_info
	else
		wResult "NORMAL" mem_info
	fi
}

cpu_used=''
get_cpu_used() {
	echo -e "#################  cpu使用率  #################"
	cpu_idle=`top -bn1 |grep Cpu |awk -F',' '{print $4}'|awk '{print $1}'|sed s/[[:space:]]//g`
	cpu_used=`awk 'BEGIN{printf "%0.2f",100-"'$cpu_idle'"}'`
	wDetail "`top -bn1 -o "%CPU"|sed  -n '1,17p'`" cpu

	my_cpu=`awk 'BEGIN{print("'$cpu_used'"*100)}'`

	if [ $my_cpu -ge 9000 ];then
		wResult "FATAL" cpu
	elif [ $my_cpu -ge 8000 ];then
		wResult "ERROR" cpu
	elif [ $my_cpu -ge 7000 ];then
		wResult "WARNING" cpu
	else
		wResult "NORMAL" cpu
	fi
}

get_cgroup_cpu_config() {
	echo -e "#################  cgroup资源检查  #################"
	if [[ -f /sys/fs/cgroup/cpuset/Gaussdb:vastbase/cpuset.cpus ]]; then
		cgroup_cpu_config=`cat /sys/fs/cgroup/cpuset/Gaussdb:vastbase/cpuset.cpus`
		if [[ -n "$cgroup_cpu_config" ]]; then
			system_cpu=$(nproc --all)
			# 当前仅适用于n-m格式的基础绑核，还需考虑`,`格式的情况
			cgroup_cpu_count=$(echo "$cgroup_cpu_config" | awk -F '-' '{if (NF==2) {print $2-$1+1} else {print 1}}')
			if [[ $cgroup_cpu_count -lt $system_cpu ]]; then
				wResult "WARNING" cgroup_cpu_config
				wDetail "cgroup CPU配置为 $cgroup_cpu_config，当前系统CPU核数为 $system_cpu，若先前进行过配置扩容，建议cgroup配置为全部CPU核数。<br>cgroup文件：/sys/fs/cgroup/cpuset/Gaussdb:vastbase/cpuset.cpus\n" cgroup_cpu_config
			else
				wResult "NORMAL" cgroup_cpu_config
				wDetail "cgroup CPU配置为 $cgroup_cpu_config，当前系统CPU核数为 $system_cpu\n" cgroup_cpu_config
			fi
		fi
	else
		wResult "NORMAL" cgroup_cpu_config
		wDetail "当前未启用vastbase cgroup资源限制\n" cgroup_cpu_config
	fi
}

root_disk_used=''
data_disk_used=''
backup_disk_used=''
io_mean=0
get_disk_info() {
	echo -e "#################  硬盘使用情况  #################"
	df_info=`df -Th`
	root_disk_used=`df -h | grep /$ | sed 's/%//' |awk '{print $5}'`
	my_root=`echo $root_disk_used|sed 's/%//g'`

	disk_fatal=`df -h | grep -v "Filesystem"|sed 's/%//'|awk '{if($5>90) print $1}'`
	error_fatal=`df -h | grep -v "Filesystem"|sed 's/%//'|awk '{if($5>80) print $1}'`
	warning_fatal=`df -h | grep -v "Filesystem"|sed 's/%//'|awk '{if($5>70) print $1}'`
	if [[ -n $disk_fatal ]];then
		wResult "FATAL" disk
	elif [[ -n $error_fatal ]];then
		wResult "ERROR" disk
	elif [[ -n $warning_fatal ]];then
		wResult "WARNING" disk
	else
		wResult "NORMAL" disk
	fi

	wDetail "根目录的磁盘使用率为: $my_root%" disk
	wDetail "$df_info" disk
}


get_net_io() {
	echo -e "#################  网络IO  #################"
	# 网络IO应较平稳，此项难以判断，仅为完善系统资源指标而收集

	net_io_detail_origin=`top -bn 3 | grep Cpu | awk -F"%" '{print $2}'`
	net_io_mean=`echo "$net_io_detail_origin" | awk '{sum+=$12} END {print sum/NR}'`
	disk_io_mean=`echo "$net_io_detail_origin" | awk '{sum+=$10} END {print sum/NR}'`
	# net_io_detail=`echo "$net_io_detail_origin" | sed s/[[:space:]]/%20/g | sed s/:/%3A/g | sed s/,/%2C/g`

	wDetail "平均网络io=$net_io_mean\n平均磁盘io=$disk_io_mean\n" net
	wDetail "$net_io_detail_origin" net
}

backup_cron_list=''
get_cron() {
	echo -e "#################  定时任务  #################"
	if [[ "$exe_user" == "$DB_USER" ]];then
		cron_list=`crontab -l | grep -v '^[[:space:]]*#'`
		cron_list="$exe_user用户:\n$cron_list"
		if [[ -n $cron_list ]];then
			wDetail "$cron_list" crontab
		else
			wDetail "$exe_use用户无定时任务或是无权限查询。" crontab
		fi
		wResult "NORMAL" crontab

	else
		cron_list=`crontab -l | grep -v '^[[:space:]]*#'`
		cron_list_db_user=`crontab -l -u $DB_USER | grep -v '^[[:space:]]*#'`
		if [[ -n $cron_list ]]||[[ -n $cron_list_db_user ]];then
			if [[ -n $cron_list_db_user ]]; then
				cron_list="$DB_USER用户:\n$cron_list_db_user\n\n$exe_user用户:\n$cron_list\n"
			else
				cron_list="$exe_user用户:\n$cron_list\n"
			fi
			wResult "NORMAL" crontab
			wDetail "$cron_list" crontab
		else
			wResult "FATAL" crontab
			wDetail "服务器没有定时任务，请检查!" crontab
		fi
	fi

}

restart_time=''
get_restart_time() {
	echo -e "#################  主机重启时间  #################"
	restart_time=`date -d "$(awk -F. '{print $1}' /proc/uptime) second ago" +"%Y-%m-%d %H:%M:%S"`
	restart_time_seconds=`date -d "$(awk -F. '{print $1}' /proc/uptime) second ago" +"%s"`
	now_seconds=`date +"%s"`

	restart_day=`echo $((($now_seconds-$restart_time_seconds) / 60 / 60 / 24))`

	wDetail "上次重启距今已过去 $restart_day 天!!\n" reboot
	wDetail "restart_time=$restart_time\n `last | grep -i reboot | head -1`" reboot
}

get_sys_log() {
	echo -e "#################  系统日志异常  #################"
	if [[ $exe_user == "root" ]];then
		syslog=`grep -iE "FATAL|ERROR|OOM|allocate memory" /var/log/messages | tail -500`
		wDetail "$syslog" syslog
		wDetail "查看系统日志中发生FATAL、ERROR或内存泄露报错的信息！" syslog
		if [[ -n $syslog ]];then
			wResult "WARNING" syslog
		else
			wResult "NORMAL" syslog
			wDetail "系统日志没有ERROR或OOM报错信息" syslog
		fi
	else
		wResult "NORMAL" syslog
		wDetail "非root用户不检查该项" syslog
	fi
}

warning_user_list=''
fatal_user_list=''
wf_temp=0
get_os_user_expire() {
	echo -e "#################  OS用户密码过期检查  #################"
	if [[ $exe_user == "root" ]];then
		while IFS=: read -r user _ uid _; do
			if [ "$uid" -ge 1000 ]; then
				password_expires=$(chage -l "$user" | awk -F: '/Password expires/ {print $2}')

				if [ "$password_expires" != " never" ]; then
					password_expires_date=$(date -d "$password_expires" +%s)
					current_date=$(date +%s)
					days_remaining=$((($password_expires_date - $current_date) / 86400))

					if [ $current_date -gt $password_expires_date ]; then
						wDetail "$user 密码已经过期" os_user_expire
						[ -z "$fatal_user_list" ] && fatal_user_list="$user" || fatal_user_list="$fatal_user_list,$user"
					else
						wDetail "$user 密码还有 $days_remaining 天过期" os_user_expire
						if [ $days_remaining -le 90 ]; then
							[ -z "$warning_user_list" ] && warning_user_list="$user" || warning_user_list="$warning_user_list,$user"
						fi
					fi
				else
					wDetail "$user 密码不会过期" os_user_expire
				fi
			fi
		done < /etc/passwd

		if [ -n "$warning_user_list" ]; then
			sed -i "1s/^/存在用户密码过期时间不足90天：$warning_user_list\n/" "$result_dir/os_user_expire_detail"
			wf_temp=1
		fi

		if [ -n "$fatal_user_list" ]; then
			sed -i "1s/^/存在密码已过期用户：$fatal_user_list\n/" "$result_dir/os_user_expire_detail"
			wf_temp=2
		fi

		if [ "$wf_temp" -eq 0 ]; then
			wResult "NORMAL" os_user_expire
		elif [ "$wf_temp" -eq 1 ]; then
			wResult "WARNING" os_user_expire
		elif [ "$wf_temp" -eq 2 ]; then
			wResult "FATAL" os_user_expire
		fi


	else
		echo "使用非root用户执行脚本，跳过OS用户密码过期检查"
		wDetail "使用非root用户进行巡检，跳过该项检查\n" os_user_expire
		wResult "NORMAL" os_user_expire
	fi
}

##############数据库信息

# db_list=`vsql -W ${PGPASSWORD} --pset=pager=off -q -A -t -c 'select datname from pg_database where datname not in ($$template0$$, $$template1$$,$$postgres$$)'`

# 不排除postgres数据库
db_list=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c 'select datname from pg_database where datname not in ($$template0$$, $$template1$$)'`

# 创建时间倒序
# db_list=`vsql -W ${PGPASSWORD} --pset=pager=off -q -A -t -c 'select "NAME" from V$DATABASE where "NAME" not in ($$template0$$, $$template1$$,$$postgres$$) order by "CREATED" desc'`

# 查询客户端版本（大于2.2.10 使用select version();不显示vastbase版本,故使用vsql -V）


big_actual_version=`vsql -V | sed -n 's/.*V\([0-9]*\).*/\1/p'`
actual_version=""
if [[ "${big_actual_version}" -le "2" ]]; then
	actual_version="2.2"
else
	actual_version="3.0"
fi

build_version=`vsql -V | sed -n 's/.*Build \([0-9]*\).*/\1/p'`

# 2210若是大于psu7(12635),则需要检查参数
commit_version=`vsql -V | awk '/commit/ {print $13}'`


# 用于判断password_force_alter参数（2.2.5.75版本之前无该参数）

five_version=$(vsql -V | grep -o '[0-9]\+\.[0-9]\+\.[0-9]\+' | cut -d '.' -f 2)


##日志目录
db_log_exist=''
db_log_dir=''
log_dir_arg=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name ='log_directory'" | sed s/[[:space:]]//g`
logging_correct_arg=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name ='logging_collector'" | sed s/[[:space:]]//g`
if [[ $logging_correct_arg == "on" ]];then
	if [[ -n "$log_dir_arg" ]];then
		if [[ "x"$log_dir_arg =~ ^x\/.* ]];then
			db_log_dir="$log_dir_arg"
		else
			db_log_dir="$PGDATA/$log_dir_arg"
		fi
	else
		db_log_dir="$PGDATA/pg_log"
	fi
fi

###集群信息

highVersionInfo=""
lowVersionInfo=""
cluster_version=""

reset_pguser=$PGUSER
reset_pgpassword=$PGPASSWORD
is_cluster='false'
is_streams='false'
is_standby=''
sync_ip_list=''
standby_count=''
cluster_info=''
is_master_status='false'

has_log_dir=''
#patroni
yml_dir=''

if [[ $exe_user == "$DB_USER" ]];then

	##vbadmin无法使用query
	unset -v PGUSER
	unset -v PGPASSWORD

	cluster_info=`vb_ctl query`
	vbquery=$(vb_ctl query | awk 'NR==3 || NR==4' | awk -F ': ' '{print $2}' | tr -d '[:blank:]' | paste -s -d ',')

	lowVersionInfo=$(hasctl version 2>/dev/null)
	highVersionInfo=$(has_ctl \-\-version 2>/dev/null)

	##重新设置为vbadmin
	export PGUSER=$reset_pguser
	export PGPASSWORD=$reset_pgpassword

elif [[ $exe_user == "root" ]];then

	highVersionInfo=$(su - ${DB_USER} -c "source ~/.bashrc;has_ctl --version" 2>/dev/null)
	lowVersionInfo=$(su - ${DB_USER} -c "source ~/.bashrc;hasctl version" 2>/dev/null)

	vbquery=$(su - $DB_USER -c "source ~/.bashrc;vb_ctl query" | awk 'NR==3 || NR==4' | awk -F ': ' '{print $2}' | tr -d '[:blank:]' | paste -s -d ',')
	cluster_info=`su - $DB_USER -c "source ~/.bashrc;vb_ctl query" `
else
	echo -e "${RED}当前用户非root、非数据库用户,请检查脚本配置!!${NC}"
	cluster_info=''
fi

IFS=',' read -ra query_result_array <<< "$vbquery"

if [[ "${query_result_array[0]}" != "Normal" ]] && [[ "${query_result_array[1]}" -gt 0 ]]; then
	##流复制
	is_streams='true'
	has_high_version=$(echo "$highVersionInfo" | sed -n 's/.*Vastbase-HAS[ -]V\?\([0-9]\+\)\..*/\1/p')
	if [[ -n "$has_high_version" ]]; then
		cluster_version=$has_high_version
	fi

	# 检查lowVersionInfo
	has_low_version=$(echo "$lowVersionInfo" | sed -n 's/.*\(HAS v\|version \)[^0-9]*\([0-9]\+\).*/\2/p' | head -n 1)
	if [[ -n "$has_low_version" ]]; then
		cluster_version=$has_low_version
	fi

	if [[ -n "$has_high_version" ]] && [[ -n "$has_low_version" ]]; then
		if [[ "${has_service_status}" != "active" ]] && [[ ! -f "${PGDATA}/postgresql.base.conf" ]]; then
			# 存在两个HAS但是HAS服务(version<2)已关闭，并且postgresql.base.conf不存在
			cluster_version=$has_high_version
			has_service_status=$(systemctl status has | grep Active | awk -F ': ' '{print $2}' | awk '{print $1}')
		else
			echo -e "${RED}同时存在两个版本的HAS,需要检查当前环境的集群设置${NC}"
			is_cluster="false"
		fi
	fi

	if ! [[ $cluster_version =~ ^[0-9]+$ ]]; then
		echo -e "$cluster_version"
		echo -e "${RED}未正确获取集群版本号${NC}"
	fi

	if (( cluster_version > 1 )); then
		if [[ "$exe_user" == "root" ]]; then
			cmServerStatus=$(su - ${DB_USER} -c "source ~/.bashrc;gs_om -t status --detail")
			cmServerCount=$(echo "${cmServerStatus}" | awk '/\[  CMServer State   \]/{flag=1;next}/\[/ && flag{flag=0}flag' | grep -v '^---' | grep -E '^[0-9]' | wc -l)
		else
			cmServerStatus=$(gs_om -t status --detail)
			cmServerCount=$(echo "${cmServerStatus}" | awk '/\[  CMServer State   \]/{flag=1;next}/\[/ && flag{flag=0}flag' | grep -v '^---' | grep -E '^[0-9]' | wc -l)
		fi

		if [[ "$cmServerCount" -gt 0 ]]; then
			echo -e "${RED}CM_SERVER节点大于0，判断为集群架构${NC}"
			is_cluster='true'
			has_log_dir=$(ps -ef | grep "${DB_USER}" | grep om_monitor | awk -F '-L' '{print $2}' |head -n 1 | sed 's/\/om_monitor//g; s/^[ \t]*//;s/[ \t]*$//; s/$/\/cm_agent/')
		else
			echo -e "${RED}CM_SERVER节点等于0，判断为主备架构${NC}"
		fi
	else
		if systemctl status has >/dev/null 2>&1; then
			echo -e "${RED}HAS服务存在,判断为集群${NC}"
			is_cluster="true"
			yml_dir=$(ps -ef |grep has |grep -v 'grep' |head -n 1 |awk -F ' ' '{print$9}' |sed 's/^[ \t]*//; s/[ \t]*$//')
			if [[ -n "${yml_dir}" ]]; then
				has_log_dir=$(cat  ${yml_dir} |grep '^log:' -A 3 |grep 'dir:'|awk -F ': ' '{print$2}' |sed 's/^[ \t]*//; s/[ \t]*$//')
			else
				echo -e "${RED}未获取到yml路径${NC}"
			fi
		else
			echo -e "${RED}HAS服务不存在,判断为非集群${NC}"
		fi
	fi
else
	echo -e "${RED}单节点${NC}"
fi

archive_mode=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'archive_mode'"`


get_cluster_routine_check(){
	echo -e "#################  集群基础项检查  #################"
	wResult "NORMAL" cluster_routine
	if [[ $is_cluster'x' == 'truex' ]]; then
		ip_array=$(vsql -W $PGPASSWORD --pset=pager=off -tA -c "select setting from pg_settings where name like 'replconninfo%' and lengthb(setting) > 0" | awk -F 'remotehost=' '{print $2}' | awk '{print $1}')
		node_count=$(($(echo "${ip_array}" | sed '/^$/d' |wc -l) + 1))
		if (( cluster_version < 2 )); then
			wDetail "DCS相关检查：\n" cluster_routine
			#DCS(查服务)、
			dcs_service_status=$(systemctl is-active dcs 2>/dev/null || echo "inactive")

			if [[ "${dcs_service_status}" != "active" ]];then
				wResult "FATAL" cluster_routine
				wDetail "当前节点DCS服务状态异常:${dcs_service_status}" cluster_routine
			else
				wDetail "当前节点DCS服务状态:${dcs_service_status}" cluster_routine
			fi

			dcs_cluster_health=$(dcsctl cluster-health 2>&1)
			dcs_cluster_health_status=$(echo "${dcs_cluster_health}" |tail -n 1 |awk -F ' ' '{print$3}')

			if [[ "${dcs_cluster_health_status}" != "healthy" ]];then
				wResult "FATAL" cluster_routine
				wDetail "DCS状态异常:\n${dcs_cluster_health}" cluster_routine
			else
				wDetail "DCS状态:\n${dcs_cluster_health}" cluster_routine
			fi

			wDetail "\nHAS相关检查：\n" cluster_routine
			wDetail "HAS版本:${lowVersionInfo}" cluster_routine

			# HAS(查服务)、
			has_service_status=$(systemctl is-active has 2>/dev/null || echo "inactive")

			if [[ "${has_service_status}" != "active" ]];then
				wResult "FATAL" cluster_routine
				wDetail "当前节点HAS服务状态异常:${has_service_status}" cluster_routine
			else
				wDetail "当前节点HAS服务状态:${has_service_status}" cluster_routine
			fi

			has_cluster_list=$(hasctl -c "${yml_dir}" list)
			has_cluster_list_info=$(echo "${has_cluster_list}"|grep -v '^+'|grep -v  '^='|grep -v '^$' |awk 'NR>1' )
			has_cluster_list_info_count=$(echo "${has_cluster_list_info}" | wc -l )
			eval "$(echo "${has_cluster_list_info}" | awk -F '|' '
			{
				gsub(/^[ \t]+|[ \t]+$/, "", $2);  # Member
				gsub(/^[ \t]+|[ \t]+$/, "", $4);  # Role
				gsub(/^[ \t]+|[ \t]+$/, "", $5);  # State

				if ($4 == "Leader") {
					printf "leader=%s\n", $2;
				}
				if ($5 != "running") {
					printf "non_running_members+=(%s)\n", $2;
				}
			}')"

			if [ ${#non_running_members[@]} -eq 0 ]; then
				if ((node_count != has_cluster_list_info_count)); then
					wResult "FATAL" cluster_routine
					non_running_str="集群运行节点数与配置节点数不一致,请检查!!!"
				else
					non_running_str="所有节点状态正常"
				fi
			else
				wResult "FATAL" cluster_routine
				non_running_str=$(printf "异常节点: %s" "${non_running_members[*]}")
			fi

			final_result="当前 Leader: ${leader:-无}\n节点状态: ${non_running_str}\n${has_cluster_list}"

			wDetail "${final_result}" cluster_routine
		else
			wDetail "集群版本:${highVersionInfo}" cluster_routine
			# 进程状态
			#CMS(进程)、
			has_server=$(ps -ef |grep has_server |grep -v 'grep')
			# CMA(进程)、
			has_agent=$(ps -ef |grep has_agent |grep -v 'grep')
			# Monitor(进程)、
			om_monitor=$(ps -ef |grep om_monitor |grep -v 'grep')

			status_string=""

			if [[ "${has_server}" != "" ]] && [[ "${has_agent}" != "" ]] && [[ "${om_monitor}" != "" ]]; then
				# wDetail "集群所有组件进程均存在" cluster_routine
				status_string="集群所有组件进程均存在，状态正常"
			else
				wResult "FATAL" cluster_routine
				if [[ "${has_server}" == "" ]]; then
					status_string+="has_server 进程不存在、"
				fi
				if [[ "${has_agent}" == "" ]]; then
					status_string+="has_agent 进程不存在、"
				fi
				if [[ "${om_monitor}" == "" ]]; then
					status_string+="om_monitor 进程不存在、"
				fi
				status_string="${status_string:0:-1},请检查!!!"
			fi
			# 集群状态
			wDetail "集群进程检查:\n${status_string}\n${cmServerStatus}" cluster_routine
		fi
			wDetail "\n数据库运行状态：\n" cluster_routine
			# DB(查status)
			if [[ "$exe_user" == "root" ]];then
				db_status=$(su - $DB_USER -c "source ~/.bashrc;vb_ctl status -D ${PGDATA}" 2>&1)
			else
				db_status=$(vb_ctl status -D "${PGDATA}")
			fi
			wDetail "${db_status}" cluster_routine
	else
		wDetail "单节点环境，不需要检查集群常规项" cluster_routine
	fi
}

	# get_cluster_log_check(){
	# 	if (( cluster_version < 2 )); then
	# 		# DCS日志
	# 		# HAS日志
	# 	else
	# 	# CMA日志
	# 	cm_agent_log=${has_log_dir}
	# 	# CMS日志
	# 	cm_server_log=$(ps -ef | grep "${DB_USER}" | grep om_monitor | awk -F '-L' '{print $2}' |head -n 1 | sed 's/\/om_monitor//g; s/^[ \t]*//;s/[ \t]*$//; s/$/\/cm_server/')
	# 	fi
	# }
get_sync_exception_check() {
	echo -e "#################  同步异常检查  #################"
	# 参数检查
	most_available_sync=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "select setting from pg_settings where name = 'most_available_sync'")

	is_standby=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "select pg_is_in_recovery()" ` # f t
	sync_ip_list_detail=`vsql -W $PGPASSWORD -c "select * from pg_settings where name like 'replconninfo%' and length(setting)>0;"`
	sync_ip_list_info=$(getSQLResult "$sync_ip_list_detail")

	sync_ip_list=`echo "$sync_ip_list_info" | awk -F"[ =]" '{print $14}' | sort | uniq`

	# 如果是主，判断是否存在异常
	if [[ "$is_standby" == "f" ]]; then
		standby_count=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select count(state) from pg_stat_replication where state = 'Streaming';"`
		# 相等则正常
		if [ `echo "$sync_ip_list" | wc -l` -eq `echo $[$standby_count+0]` ];then
			wResult "NORMAL" sync_exception
		else
			wResult "WARNING" sync_exception
		fi
	fi

	# 集群检查参数
	if [[ $is_cluster'x' == 'truex' ]] || [[ $is_streams'x' == 'truex' ]];then
		if [[ "${most_available_sync}" == "off" ]]; then
			wDetail "most_available_sync=${most_available_sync} --建议设置为on" sync_exception
			wResult "WARNING" sync_exception
		else
			wDetail "most_available_sync=${most_available_sync}\n" sync_exception
		fi
	fi

	wDetail "is_cluster=$is_cluster\nis_standby=$is_standby\nstandby_count=$standby_count\n\n" sync_exception
	wDetail "$sync_ip_list_detail\n" sync_exception
	wDetail "$cluster_info" sync_exception
}


get_time_sync_check(){
	echo -e "#################  时间差异检查  #################"
	wResult "NORMAL" time_sync
	local timeSyncData=""
	local localTimeStamp=""
	local remoteTimeStamp=""
	if [[ $is_cluster'x' == 'truex' ]] || [[ $is_streams'x' == 'truex' ]];then
		ipArray=$(vsql -W $PGPASSWORD --pset=pager=off -tA -c "select setting from pg_settings where name like 'replconninfo%' and lengthb(setting) > 0" | awk -F 'remotehost=' '{print $2}' | awk '{print $1}')
		nodeCount=$(($(echo "${ipArray}" | sed '/^$/d' |wc -l) + 1))
		if [[ -n "${ipArray}" ]]; then

			IFS=$'\n' read -r -d '' -a ipList <<< "$ipArray"

			for ip in "${ipList[@]}"; do
				localTimeStamp=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select now()" | awk '{$1=$1;print}')
				remoteTimeStamp=$(vsql -U $PGUSER -W $PGPASSWORD -d $PGDATABASE -h $ip --pset=pager=off -q -A -t -c "select now()"  2>/dev/null | awk '{$1=$1;print}')
				if [[ -n "${remoteTimeStamp}" ]]; then
					lTimeStamp=$(date -d "$localTimeStamp" +%s.%N)
					rTimeStamp=$(date -d "$remoteTimeStamp" +%s.%N)

					sec1=${lTimeStamp%.*}
					nsec1=${lTimeStamp#*.}
					sec2=${rTimeStamp%.*}
					nsec2=${rTimeStamp#*.}

					# 计算秒和纳秒差异
					secDiff=$((sec2 - sec1))
					nsecDiff=$((10#$nsec2 - 10#$nsec1))

					# 调整差异值
					if (( nsecDiff < 0 )); then
					nsecDiff=$((nsecDiff + 1000000000))
					secDiff=$((secDiff - 1))
					fi

					# 判断差异是否小于1秒
					if (( secDiff == 0 && nsecDiff < 1000000000 )); then
					# echo "时间差异不到1秒"
						wDetail "${ip}时间与本地环境相差不到1秒\n" time_sync
					else
					# echo "时间差异超过1秒"
						wDetail "${ip}时间与本地环境相差超过1秒!!!\n" time_sync
						wResult "FATAL" time_sync
					fi
				else
						wDetail "${ip}未获取到时间,请检查数据库是否正常运行!!!\n" time_sync
						wResult "FATAL" time_sync
				fi
			done
		else
			wDetail "未获取到IP列表,请检查!!!" time_sync
			wResult "ERROR" time_sync
		fi

	else
			wDetail "单节点,不检查该项" time_sync
	fi
}


slave_latency_mb_arr=0
slave_latency_mb=0
get_sync_latency_check() {
	echo -e "#################  同步延迟检查  #################"

	if [[ $is_cluster'x' == 'truex' ]] || [[ $is_streams'x' == 'truex' ]];then
		if [[ $is_standby'x' == 'fx' ]]; then
			standby_count=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select count(*) from pg_stat_replication where state = 'Streaming';"`

			slots_status_list=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select active from pg_replication_slots where slot_type='physical';" `

			slave_latency_mb_list_detail=`vsql -W $PGPASSWORD -c "SELECT
			usename, application_name, client_addr, client_hostname, client_port, backend_start, state, sync_state,
			pg_xlog_location_diff(A.c1, receiver_replay_location) /(1024 * 1024) AS slave_latency_MB,
			pg_xlog_location_diff(A.c1, sender_sent_location) /(1024 * 1024) AS send_latency_MB,
			pg_xlog_location_diff(A.c1, receiver_flush_location) /(1024 * 1024) AS flush_latency_MB,
			now()::timestamptz AS query_time
			FROM pg_stat_replication, pg_current_xlog_location() AS A(c1);"`

			slave_latency_mb_info=$(getSQLResult "$slave_latency_mb_list_detail")
			slave_latency_mb_list=`echo "$slave_latency_mb_info" | awk -F"|" '{print $9}'`

			if [[  $standby_count -eq 1 ]]; then
				slave_latency_mb=`echo $slave_latency_mb_list|cut -f1 -d"."`

				if [[  $slave_latency_mb -ge 1024 ]]; then
					slot_result="ERROR"
				elif [[  $slave_latency_mb -ge 100 ]]&&[[ $slave_latency_mb -lt 1024 ]]; then
					slot_result="WARNING"
				elif [[  $slave_latency_mb -lt 100 ]];then
					slot_result="NORMAL"
				fi
			elif [[ $standby_count -eq 2 ]]; then
				for slave_latency_mb_arr in `echo "$slave_latency_mb_list"`
				do
					slave_latency_mb=`echo $slave_latency_mb_arr|cut -f1 -d"."`
					if [[ $slave_latency_mb -ge 1024 ]]; then
						slot_result="ERROR"
						break;
					elif [[  $slave_latency_mb -ge 100 ]]&&[[  $slave_latency_mb_arr -lt 1024 ]]; then
						slot_result="WARNING"
						break;
					elif [[  $slave_latency_mb -lt 100 ]];then
						slot_result="NORMAL"
					fi
				done
			else
				slot_result="WARNING"
			fi

			for slots_status in `echo "$slots_status_list"`
			do
				if [[ "$slots_status" == "f" && "$is_standby" == "f" ]]; then
					slot_result="FATAL"
					wDetail "存在异常复制槽" sync_latency
					break;
				fi
			done

			wResult "$slot_result" sync_latency
			wDetail "$slave_latency_mb_list_detail" sync_latency
		else
			wResult "NORMAL" sync_latency
			wDetail "此节点为备节点，无法判断同步延迟情况！！！" sync_latency
		fi
	else
		wResult "NORMAL" sync_latency
		wDetail "单机环境，不需要判断同步延迟情况！！！" sync_latency
	fi
}


days_diff() {
    local date1=$1
    local date2=$2
    local diff=$(( ( $(date -d "$date2" +%s) - $(date -d "$date1" +%s) ) / 86400 ))
    echo "$diff"
}


convert_size() {
    local size=$1
    local units=("B" "KB" "MB" "GB" "TB")
    local i=0

    while (( size >= 1024 && i < ${#units[@]} - 1 )); do
        size=$((size / 1024))
        i=$((i + 1))
    done

    echo "${size} ${units[$i]}"
}


has_log_size=''
cm_log_size=0
latest_time=""
latest_file=""
cm_file=''
get_switchover_time_check() {
	echo -e "#################  近期切换检查  #################"
	if [[ $is_cluster'x' == 'truex' ]];then
		if [[ -z "${has_log_dir}" ]]; then
		echo -e "${RED}未获取到高可用组件日志${NC}"
			wResult "ERROR" switchover_time
			wDetail "未获取到高可用组件日志!!!" switchover_time
			# 结束函数
			return 0
		fi
		if (( cluster_version < 2 )); then
			has_log_file="${has_log_dir}/patroni.log"
			has_log_size=`du -sb "$has_log_dir" |awk '{print $1}'`
			if [[ $has_log_size -gt 1073741824 ]]; then
				wResult "WARNING" switchover_time
				wDetail "HAS_LOG日志大于1GB，请检查HAS配置的规范！" switchover_time
			else
				start_time=`cat $has_log_file|grep "start" |tail -1 |awk '{print $1,$2}'`
				stop_time=`cat $has_log_file|grep "stop" |tail -1 |awk '{print $1,$2}'`

				my_start=`date -d "$start_time" +%s`
				my_stop=`date -d "$stop_time" +%s`

				if [[ $start_time'x' != 'x' ]] && [[ $stop_time'x' != 'x' ]];then
					if [[ $my_start -lt $my_stop ]] ; then
						wDetail "最近一次发生故障切换时间为$stop_time" switchover_time
					else
						wDetail "最近一次发生故障切换时间为$start_time" switchover_time
					fi
				else
					wDetail "没有获取到最近一次发生故障切换时间！！" switchover_time
				fi

				switchover_time=`cat $has_log_file|grep "switchover" | tail -1 | awk '{print $1,$2}'`

				if [[ $switchover_time'x' != 'x' ]];then
					my_switchover=`date -d "$switchover_time" +%s`
					gap_time=$(($(date +%s) - $my_switchover))
					if [ $gap_time -ge 604800 ];then
						wResult "NORMAL" switchover_time
						wDetail "最近一次发生主备切换时间为$switchover_time,超过了1周的时间" switchover_time
					else
						wResult "WARNING" switchover_time
						wDetail "最近一次发生主备切换时间为$switchover_time,没有超过1周的时间" switchover_time
					fi
				else
					wDetail "集群没有发生主备切换" switchover_time
				fi
			fi
		else
			cm_file=`find ${has_log_dir} -name "has_agent*" -type f`


			while IFS= read -r file; do
				if [ -f "$file" ]; then
					file_size=$(du -b "$file" | cut -f1)
					cm_log_size=$((cm_log_size + file_size))
				fi

				if [[ $file == *.gz ]]; then
					current_m_time=$(zcat "$file" | grep "ProcessCmsMsg LOG: .*over msg from cm_server, data_dir :" | tail -1 | awk '{print $1, $2}')
					current_o_time=$(zcat "$file" | grep "process_lock_chosen_primary_command succeed! command: select \* from pg_catalog.disable_conn" | tail -1 | awk '{print $1, $2}')
				else
					current_m_time=$(cat "$file" | grep "ProcessCmsMsg LOG: .*over msg from cm_server, data_dir :" | tail -1 | awk '{print $1, $2}')
					current_o_time=$(cat "$file" | grep "process_lock_chosen_primary_command succeed! command: select \* from pg_catalog.disable_conn" | tail -1 | awk '{print $1, $2}')
				fi

				if [ -n "$current_m_time" ] || [ -n "$current_o_time" ]; then
					if [ -n "$current_m_time" ] && ( [ -z "$latest_time" ] || [[ "$current_m_time" > "$latest_time" ]] ); then
						latest_time="$current_m_time"
						latest_file="$file"
					fi

					if [ -n "$current_o_time" ] && ( [ -z "$latest_time" ] || [[ "$current_o_time" > "$latest_time" ]] ); then
						latest_time="$current_o_time"
						latest_file="$file"
					fi
				fi
			done <<< "$cm_file"

			if [[ $cm_log_size -gt 0 ]]; then
				wDetail "cm_agent日志的大小约为 $(convert_size $cm_log_size)\n" switchover_time
			fi
			if [[ -n $latest_time ]]; then
				current_time=$(date '+%Y-%m-%d %H:%M:%S')
				diff_days=$(days_diff "$latest_time" "$current_time")
				if (( diff_days >= 7 )); then
					wResult "NORMAL" switchover_time
					wDetail "最近一次发生切换的时间为$latest_time,超过了一周的时间" switchover_time
				else
					wResult "WARNING" switchover_time
					wDetail "最近一次发生切换的时间为$latest_time,没有超过一周的时间" switchover_time
				fi
			else
				wResult "NORMAL" switchover_time
				wDetail "未获取到近期切换时间，近期未发生切换" switchover_time
			fi
		fi
	else
		wResult "NORMAL" switchover_time
		wDetail "非集群环境,没有高可用组件!!!" switchover_time
	fi
}

# repl_slots=''
exception_repl_slot_list=''
repl_slots_status='true' # true 正常， false 异常
get_repl_slot_status_check() {
	echo -e "#################  复制槽异常检查  #################"

	if [[ "$is_standby" == "f" ]]; then

		exception_repl_slot_list_detail=`vsql -W $PGPASSWORD -c "select * from pg_replication_slots where active='f'"`
		exception_repl_slot_list_info=$(getSQLResult "$exception_repl_slot_list_detail")
		exception_repl_slot_list=`echo "$exception_repl_slot_list_info" | awk -F"|" '{print $1}'`
		if [[ -n "$exception_repl_slot_list" ]]; then
			repl_slots_status='false'
			wDetail "$exception_repl_slot_list_detail" repl_slot
			wResult "FATAL" repl_slot
		else
			wResult "NORMAL" repl_slot
			wDetail "没有状态异常复制槽。\n$exception_repl_slot_list_detail" repl_slot
		fi
	else
			wResult "NORMAL" repl_slot
			wDetail "该节点为备库。\n$exception_repl_slot_list_detail" repl_slot
	fi
}

has_log_detail=''
get_recent_has_log_check() {
	local has_log_file=""
	echo -e "#################  近期HAS日志检查  #################"
	if [[ $is_cluster = "true" ]]; then
		if (( cluster_version > 1 )); then
			has_log_file=$(find "${has_log_dir}" -name "has_agent*-current.log")
		else
			has_log_file="${has_log_dir}/patroni.log"
		fi
		# TODO: 判断文件是否存在？
		if [[ -e $has_log_file ]]; then
			has_log_info=''
			if [[ $has_log_size -gt 1073741824 ]]; then
				has_log_info=`grep -iE 'ERROR|FATAL|PANIC' "${has_log_file}" |tail -2000 `
			else
				has_log_info=`grep -iE 'ERROR|FATAL|PANIC' "${has_log_file}" |tail -500`
			fi
			if [[ -n $has_log_info ]]; then
				wResult "WARNING" has_log
			else
				wResult "NORMAL" has_log
				wDetail "has日志没有FATAL、ERROR、function PANIC 报错" has_log
			fi
		else
			wResult "WARNING" has_log
			wDetail "没有HAS日志，请检查HAS_LOG参数配置是否正确！" has_log
		fi
	else
		wResult "UNKONWN" has_log
		wDetail "非集群环境，没有 has 组件！根据业务需要，建议升级为集群" has_log
	fi
	wDetail "$has_log_info" has_log
}



get_has_lib_check(){
	echo -e "#################  HAS依赖检查  #################"
	wResult "NORMAL" has_lib_check
	if [[ $is_streams'x' == 'truex' ]];then
		if (( cluster_version < 2 )); then
			if type hasctl >/dev/null 2>&1; then
				has_version_detail=`hasctl version`
				tmp_clean_setting=`cat /usr/lib/tmpfiles.d/tmp.conf  |grep 'X /tmp/_MEI*'`
				wDetail "当前HAS版本为:$has_version_detail" has_lib_check

				if [[ $has_version_detail == *"hasctl version"* ]]; then
					mei_dirs=($(find /tmp -type d -name "_MEI*"))
					if [ ${#mei_dirs[@]} -eq 1 ]; then
						wDetail "tmp下的_MEI开头的依赖目录是：${mei_dirs[0]}" has_lib_check
					elif [ ${#mei_dirs[@]} -gt 1 ]; then
						wDetail "tmp下存在多个_MEI开头的目录：" has_lib_check
						for dir in "${mei_dirs[@]}"; do
							wDetail "$dir" has_lib_check
						done
					else
						wDetail "tmp下未找到_MEI开头的依赖目录" has_lib_check
					fi
					if [ -n "$tmp_clean_setting" ]; then
						wDetail "已配置tmp目录排除规则:\n$tmp_clean_setting" has_lib_check
					else
						wResult "FATAL" has_lib_check
						wDetail "未配置tmp目录排除规则\n建议在/usr/lib/tmpfiles.d/tmp.conf配置文件中添加X /tmp/_MEI*以避免has依赖被清理" has_lib_check
					fi
					# 在这里执行针对hasctl version输出的处理
				elif [[ $has_version_detail == *"HAS v"* ]]; then
					has_version=`echo "$has_version_detail" | awk -F'[v.()]' '{print $2"."$3}'`
					has_build_version=`echo "$has_version_detail" | awk -F'[() ]' '/v/{print $4}'`

					#  检查HAS版本
					IFS='.' read -ra version_parts <<< "$has_version"
						major_version=${version_parts[0]}
						minor_version=${version_parts[1]}

						if [ $major_version -eq 1 ] && [ $minor_version -gt 2 ]; then
							wDetail "该版本HAS依赖不在/tmp下，无被清理风险" has_lib_check
						elif [ $major_version -eq 1 ] && [ $minor_version -eq 2 ]; then
							if [ $has_build_version -gt 17 ]; then
								wDetail "该版本HAS依赖不在/tmp下，无被清理风险" has_lib_check
							else
								mei_dirs=($(find /tmp -type d -name "_MEI*"))
								if [ ${#mei_dirs[@]} -eq 1 ]; then
									wDetail "tmp下的_MEI开头的依赖目录是：${mei_dirs[0]}" has_lib_check
								elif [ ${#mei_dirs[@]} -gt 1 ]; then
									wDetail "tmp下存在多个_MEI开头的目录：" has_lib_check
									for dir in "${mei_dirs[@]}"; do
										wDetail "$dir" has_lib_check
									done
								else
									wDetail "tmp下未找到_MEI开头的依赖目录" has_lib_check
								fi

								if [ -n "$tmp_clean_setting" ]; then
									wDetail "已配置tmp目录排除规则\n$tmp_clean_setting" has_lib_check
								else
									wResult "FATAL" has_lib_check
									wDetail "未配置tmp目录排除规则\n建议在/usr/lib/tmpfiles.d/tmp.conf配置文件中添加X /tmp/_MEI*以避免has依赖被清理" has_lib_check
								fi
							fi
						else
							:
						fi
					else
						echo "无法识别的输出格式"
					fi
			else
				wDetail "hasctl命令不存在！可能为非集群" has_lib_check
			fi

		else
			wDetail "当前为CM架构HAS,不进行该检查" has_lib_check
		fi

	else
		wDetail "非集群环境，不进行该检查" has_lib_check
	fi
}


# TODO:合并至集群日志检查项里
get_recent_dcs_log_check() {
	echo -e "#################  近期DCS检查  #################"

	if [[ $is_cluster'x' == 'truex' ]];then

		if (( cluster_version < 2 )); then
			cluster_health=`etcdctl cluster-health 2>/dev/null`
			cluster_health_2=`dcsctl cluster-health 2>/dev/null`

			if [[ -n "$cluster_health" ]]||[[ -n "$cluster_health_2" ]]; then
				dcs_healthy=''
				if [[ -n "$cluster_health" ]]; then
					dcs_healthy=`etcdctl cluster-health |grep "cluster is healthy"`
				else
					dcs_healthy=`dcsctl cluster-health |grep "cluster is healthy"`
					cluster_health=$cluster_health_2
				fi

				if [[ -n "$dcs_healthy" ]];then
					wResult "NORMAL" dcs_log
				else
					wResult "UNKOWN" dcs_log
				fi

				wDetail "$cluster_health" dcs_log

			else
				wResult "WARNING" dcs_log
				wDetail "没有etcdctl cluster-health或dcsctl cluster-health结果" dcs_log
			fi

			wDetail "`grep -i "overloaded" /var/log/messages`" dcs_log
			wDetail "`grep -i "time differece" /var/log/messages`" dcs_log
		else
			wDetail "当前为CM架构HAS,不使用DCS组件" dcs_log
		fi

	else
		wResult "NORMAL" dcs_log
		wDetail "非集群环境,没有 dcs 组件！！！建议根据业务需要，升级为集群架构" dcs_log
	fi
}

##########################2. 业务连续性检查
db_version=''
get_db_version_status() {
	echo -e "#################  数据库版本信息检查  #################"
	if [[ "$exe_user" == "root" ]];then
		db_version=$(su - $DB_USER -c "source ~/.bashrc;vsql -V" |awk -F 'vsql ' '{print$2}')
	else
		db_version=$(vsql -V |awk -F 'vsql ' '{print$2}')
	fi

	wDetail "$db_version" db_version
}


db_info=''
get_db_info() {
	echo -e "#################  数据库信息检查  #################"
	db_info_detail=`vsql -W $PGPASSWORD -c "select datname,pg_encoding_to_char(encoding),datcollate,datcompatibility from pg_database where datname not in ('template0','template1');"`
	wDetail "$db_info_detail" db_info
}



# TODO: postmaster.pid 是否为空 进行判断
db_pid=''
db_start_time=''
db_start_time_detail=''
get_db_instance_status() {
	echo -e "#################  实例状态检查  #################"
	db_start_time_detail=`vsql -W $PGPASSWORD -t -c "select pg_postmaster_start_time()"`
	db_start_time=$(getSQLResult "$db_start_time_detail")

	# root 用户无法执行
	# db_pid=`vb_ctl status | grep -i PID | awk -F":" '{print $3}'| awk -F")" '{print $1}' | sed s/[[:space:]]//g`

	db_pid=`cat $PGDATA/postmaster.pid | head -1`
	wDetail "db_pid=$db_pid\n\n上次实例启动时间:\n$db_start_time_detail" db_instance
}


total_conn=''
active_conn=''
distribution_conn=''
max_conn=''
get_db_conn_check() {
	echo -e "#################  数据库连接检查  #################"
	total_conn_detail=`vsql -W $PGPASSWORD -c "select count(*) as total_conn from pg_stat_activity"`
	total_conn=$(getSQLResult "$total_conn_detail")

	active_conn_detail=`vsql -W $PGPASSWORD -c "select count(*) as active_conn from pg_stat_activity where state='active'"`
	active_conn=$(getSQLResult "$active_conn_detail")

	distribution_conn_detail=`vsql -W $PGPASSWORD -c "select usename,datname,client_addr,count(*) from pg_stat_activity group by usename,datname,client_addr order by count(*) desc"`
	wDetail "$total_conn_detail\n\n$active_conn_detail\n\n$distribution_conn_detail\n" db_conn

	max_conn=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name ='max_connections'" | tr -d " "`

	# let "conn_per=total_conn*100/max_conn"
	conn_per=`awk -v x="$total_conn" -v y="$max_conn" 'BEGIN{printf ("%.0f\n",x/y*100)}'`

	if [ $conn_per -ge 90 ];then
		wResult "FATAL" db_conn
	elif [ $conn_per -ge 80 ];then
		wResult "WARNING" db_conn
	else
		wResult "NORMAL" db_conn
	fi
}

archive_command=''
archive_dest=''
archive_dir=''
remote_check=''
get_db_archive_status() {
	echo -e "#################  归档状态检查  #################"
	archive_command=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'archive_command'"`
	archive_dest=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'archive_dest'"`
	wDetail "archive_command=$archive_command\narchive_dest=$archive_dest" db_archive
	remote_check=''
	probackup_check=''

	#判断是否开启归档
	if [[ $archive_mode == "off" ]];then
		wResult "FATAL" db_archive
		wDetail "archive_mode=$archive_mode\n没有开启归档\n" db_archive
	else
		wDetail "archive_mode=$archive_mode\n本机已开启归档\n" db_archive

		#检查归档目录和归档命令
		if [[ $archive_dest'x' != 'x' ]];then
			archive_dir="$archive_dest"
			#如果归档命令archive_command存在
		elif [[ $archive_command'x' != 'x' ]];then
			#判断是否用probackup归档
			probackup_check=`echo "$archive_command"|grep -iE "pg_probackup|vb_probackup"`

			#判断是否开启远程归档
			remote_check=`echo "$archive_command"|grep -iE "scp|remote-host"`

			if [[ -n "$remote_check" ]];then
				wDetail "归档配置了远程，请注意！" db_archive
			fi

			#获取probackup命令中的归档目录
			if [[ -n "$probackup_check" ]];then
				BACKUP_DIR=`echo "$archive_command" |awk 'BEGIN{FS="-B";}{sub("^[ ]*","",$2);print $2}'|awk '{print $1}'  | sed 's/=//g'`
				BACKUP_INSTANCE=`echo "$archive_command" |awk 'BEGIN{FS="--instance";}{sub("^[ ]*","",$2);print $2}'|awk '{print $1}'  | sed 's/=//g'`
				archive_dir="$BACKUP_DIR/wal/$BACKUP_INSTANCE"
			else
				normal_backup_way=`echo "$archive_command"|grep -iE "%f|%p"`
				if [[ -n $normal_backup_way ]];then
					archive_dir=`echo "$archive_command"|awk 'BEGIN{FS="%p";}{sub("^[ %p]*","",$2);sub("[ %f]*$","",$2);sub("/$","",$2);print $2}'`
				else
					wResult "WARNING" db_archive
					wDetail "没有找到归档目录!" db_archive
				fi
			fi

		else
			wResult "FATAL" db_archive
			wDetail "没有设置归档命令 archive_command 或归档目录 archive_dest!" db_archive
		fi

		ssh_enable=''
		latest_archive_file=''
		#检查归档文件
		if [[ -n "$archive_dir" ]] || [[ -n "$remote_check" ]];then
			##远程归档
			if [[ -n "$remote_check" ]];then
				#根据远程归档命令。判断
				if [[ -n "$probackup_check" ]];then
					remote_host=`echo "$archive_command" |awk 'BEGIN{FS="--remote-host";}{sub("^[ ]*","",$2);print $2}'|awk '{print $1}' |sed 's/=//g'`
				else
					remote_host=`echo "$archive_dir"| awk -F ':' '{print $1}'`
					archive_dir=`echo "$archive_dir"| awk -F ':' '{print $2}'`
				fi
				wDetail "远程归档host:$remote_host\n远程归档目录:$archive_dir" db_archive

				#如果exe_user是root用户，且需要切换到数据库用户去ssh，否则直接ssh(默认数据库用户能直接ssh)
				if [[ $exe_user == "root" ]];then
					ssh_enable=`sudo -u $DB_USER ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "ls"`
					#判断上一步执行是否成功
					if [ $? -ne 0 ]; then
						wResult "UNKOWN" db_archive
						wDetail "无法SSH登录远程归档host" db_archive
						break
					else
						xlog_exist=`sudo -u $DB_USER ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "ls $archive_dir/00* |head -2"`
						if [ $? -ne 0 ]; then
							wResult "UNKOWN" db_archive
							wDetail "执行SSH远程检查归档文件失败" db_archive
							break
						fi
						xlog_size=`sudo -u $DB_USER ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "du -sm $archive_dir |awk '{print \\$1}'"`
						oldest_archive_file=`echo "$xlog_exist" |tail -1|awk '{print $NF}'`
						latest_archive_file=`sudo -u $DB_USER ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "ls -trl $archive_dir |tail -1"`
						oldest_archive_day=`sudo -u $DB_USER ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "stat "$oldest_archive_file" |grep Modify|awk '{print \\$2}'"`

					fi
				else
					ssh_enable=`ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "ls"`
					#判断上一步执行是否成功
					if [ $? -ne 0 ]; then
						wResult "UNKOWN" db_archive
						wDetail "无法SSH登录远程归档host" db_archive
						break
					else

						xlog_exist=`ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "ls $archive_dir/00* |head -2"`
						if [ $? -ne 0 ]; then
							wResult "UNKOWN" db_archive
							wDetail "执行SSH远程检查归档文件失败" db_archive
							break
						fi
						xlog_size=`ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "du -sm $archive_dir |awk '{print \\$1}'"`
						oldest_archive_file=`echo "$xlog_exist" |tail -1|awk '{print $NF}'`
						latest_archive_file=`ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "ls -trl $archive_dir |tail -1"`
						oldest_archive_day=`ssh $remote_host -o BatchMode=yes -o StrictHostKeyChecking=no "stat "$oldest_archive_file" |grep Modify|awk '{print \\$2}'"`

					fi
				fi
				##远程检查归档文件
				if [[ -n $xlog_exist ]];then
					if [ $xlog_size -gt 512000 ];then
						wResult "UNKOWN" db_archive
						wDetail "目录$archive_dir里文件大于500GB，为${xlog_size}MB，为避免巡检影响服务器性能，请手动检查有没有配置归档定时清理，及近期归档文件是否正常生成！！！" db_archive
					else
						oldest_archive_file=`echo "$xlog_exist" |tail -1|awk '{print $NF}'`

						#latest_archive_file=`ls -trl $archive_dir |tail -1`
						latest_archive_date=`echo "$latest_archive_file"|awk '{print $7}'`
						latest_archive_time=`echo "$latest_archive_file"|awk '{print $8}'|awk -F: '{print $1}'`
						now_date=`date +%d`
						now_time=`date +%H`
						now_day=`date +%Y-%m-%d`
						gap_second=`expr $(date +%s -d $now_day) - $(date +%s -d $oldest_archive_day)`
						gap_days=`awk 'BEGIN{print "'$gap_second'"/60/60/24}'`


						if [ $latest_archive_date -ne $now_date ];then
							wResult "FATAL" db_archive
							wDetail "今日没有产生归档文件" db_archive
							if [ $gap_days -gt 15 ];then
								wDetail "归档目录的最早文件日期超过15天，请检查删除归档配置！！！" db_archive
							fi

						elif [ $latest_archive_time -ne $now_time ];then
							wResult "WARNING" db_archive
							wDetail "一个小时内没有产生归档文件" db_archive
							if [ $gap_days -gt 15 ];then
								wDetail "归档目录的最早文件日期超过15天，请检查删除归档配置！！！" db_archive
							fi
						else
							wResult "NORMAL" db_archive
							wDetail "远程归档xlog日志正常！" db_archive
						fi
					fi
				else
					wResult "WARNING" db_archive
					wDetail "本地归档目录里没有发现归档文件！！！" db_archive
					if [[ $is_standby'x' == 'tx' ]]; then
						wDetail "现在节点为备节点" db_archive
					fi
				fi

			else
				##本地归档处理逻辑
				xlog_exist=`ls -trl $archive_dir/00* |head -2`
				if [[ -n $xlog_exist ]];then
					xlog_size=`du -sm $archive_dir|awk '{print $1}'`
					#如果归档目录大于500GB
					if [[ $xlog_size -gt 512000 ]];then
						wResult "UNKOWN" db_archive
						wDetail "目录$archive_dir里文件大于500GB，为${xlog_size}MB，为避免巡检影响服务器性能，请手动检查有没有配置归档定时清理，及近期归档文件是否正常生成！！！" db_archive
					else
						oldest_archive_file=`echo "$xlog_exist" |tail -1|awk '{print $NF}'`
						oldest_archive_day=`stat "$oldest_archive_file" |grep Modify|awk '{print $2}'`
						latest_archive_file=`ls -trl $archive_dir |tail -1`
						latest_archive_date=`echo "$latest_archive_file"|awk '{print $7}'`
						latest_archive_time=`echo "$latest_archive_file"|awk '{print $8}'|awk -F: '{print $1}'`
						now_date=`date +%d`
						now_time=`date +%H`
						now_day=`date +%Y-%m-%d`
						gap_second=`expr $(date +%s -d $now_day) - $(date +%s -d $oldest_archive_day)`
						gap_days=`awk 'BEGIN{print "'$gap_second'"/60/60/24}'`


						if [ $latest_archive_date -ne $now_date ];then
							wResult "FATAL" db_archive
							wDetail "今日没有产生归档文件" db_archive
							if [ $gap_days -gt 15 ];then
								wDetail "归档目录的最早文件日期超过15天，请检查删除归档配置！！！" db_archive
							fi

						elif [ $latest_archive_time -ne $now_time ];then
							wResult "WARNING" db_archive
							wDetail "一个小时内没有产生归档文件" db_archive
							if [ $gap_days -gt 15 ];then
								wDetail "归档目录的最早文件日期超过15天，请检查删除归档配置！！！" db_archive
							fi
						else
							wResult "NORMAL" db_archive
						fi
					fi

				else
					wResult "WARNING" db_archive
					wDetail "本地归档目录里没有发现归档文件！！！" db_archive
					if [[ $is_standby'x' == 'tx' ]]; then
						wDetail "现在节点为备节点" db_archive
					fi
				fi

			fi

		else
			wResult "WARNING" db_archive
			wDetail "没有找到归档目录" db_archive
		fi
	fi

}


backup_state=''
backup_time=''
backup_state_result=''
get_db_backup_status() {
	echo -e "#################  备份状态检查  #################"
	if [[ -d "$BACKUP_DIR/backups" ]]; then
		bk_list=$(find $BACKUP_DIR/backups -mindepth 1 -maxdepth 1 -type d -exec basename {} \;)
		for bk in $bk_list
		do
			db_backup_status_detail=`vb_probackup show -B $BACKUP_DIR --instance $bk`
			recent_backup=`vb_probackup show -B $BACKUP_DIR  --instance $bk | grep -Ev "^$" | head -4 | tail -1`
			backup_state=`echo $recent_backup | awk '{print $NF}'`
			backup_time=`echo $recent_backup | awk '{print $4,$5}'`

			if [[ "$recent_backup" =~ ^=+$ ]]; then

				if [[ "${is_standby}" == "f" ]]; then
					wResult "FATAL" db_backup
					wDetail "$bk实例从未进行过备份！！！\n" db_backup
				else
					wResult "NORMAL" db_backup
					wDetail "${bk}实例从未进行过备份，该节点为备节点，状态正常\n" db_backup
				fi

			elif [[ $backup_state'x' != "x" ]] && [[ $backup_time'x' != "x" ]];then

				if [[ "$recent_backup" == *"----"* ]]; then
					wDetail "$bk实例最近一次备份未成功！！！\n" db_backup
					wResult "FATAL" db_backup
					wDetail "$db_backup_status_detail\n" db_backup
				else
					backup_time_secends=`date -d "$backup_time second ago" +"%s"`
					now_seconds=`date +"%s"`
					# recent_backup_day=`echo $((($now_seconds-$backup_time_secends) / 60 / 60 / 24))`

					my_gap=$(($(date +%s) - $backup_time_secends))
					if [ $my_gap -gt 86400 ];then
						wResult "FATAL" db_backup
						wDetail "$bk实例近一天内没有备份！！！" db_backup
						wDetail "$db_backup_status_detail\n" db_backup
					else
						if [[ $backup_state == "OK" ]] ; then
							wDetail "$bk实例最近一次备份成功,备份时间为$backup_time\n" db_backup
							wResult "NORMAL" db_backup
							wDetail "$db_backup_status_detail\n" db_backup
						elif [[ $backup_state == "DONE" ]] ; then
							wDetail "$bk实例最近一次备份成功但未进行验证,备份时间为$backup_time\n" db_backup
							wResult "WARNING" db_backup
							wDetail "$db_backup_status_detail\n" db_backup
						elif [[ $backup_state == "ERROR" ]] ; then
							wDetail "$bk实例最近一次备份失败！！！\n" db_backup
							wResult "FATAL" db_backup
							wDetail "$db_backup_status_detail\n" db_backup
						else
							wDetail "$bk实例最近一次备份未成功！！！\n" db_backup
							wResult "FATAL" db_backup
							wDetail "$db_backup_status_detail\n" db_backup
						fi
					fi
				fi
			else
				wResult "ERROR" db_backup
				wDetail "没有获取vb_probackup的备份信息！！！\n" db_backup
			fi

		done
	else
		wResult "ERROR" db_backup
		wDetail "没有找到备份目录${BACKUP_DIR}/backups" db_backup
	fi
}



process_use_rate=''
dynamic_use_rate=''
dynamic_peak_rate=''
shared_use_rate=''
get_db_total_memory_detail() {
	echo -e "#################  数据库内存检查  #################"
	db_total_memory_detail=`vsql -W $PGPASSWORD -c "SELECT process_used_memory/max_process_memory as process_use_rate,
	dynamic_used_memory/max_dynamic_memory as dynamic_use_rate,
	dynamic_peak_memory/max_dynamic_memory as dynamic_peak_rate,
	shared_used_memory/max_shared_memory as shared_use_rate
	FROM pg_total_memory_detail pivot(
		sum(memorymbytes) for memorytype in ('max_process_memory' as max_process_memory,'process_used_memory' as process_used_memory,'max_dynamic_memory' as max_dynamic_memory,
		'dynamic_used_memory' as dynamic_used_memory, 'dynamic_peak_memory' as dynamic_peak_memory,'max_shared_memory' as max_shared_memory, 'shared_used_memory' as shared_used_memory ));"`
		db_total_memory_info=$(getSQLResult "$db_total_memory_detail")

		process_use_rate=`echo "$db_total_memory_info" | awk -F"|" '{printf "%.0f\n",$1*100}'`
		dynamic_use_rate=`echo "$db_total_memory_info" | awk -F"|" '{printf "%.0f\n",$2*100}'`
		dynamic_peak_rate=`echo "$db_total_memory_info" | awk -F"|" '{printf "%.0f\n",$3*100}'`
		shared_use_rate=`echo "$db_total_memory_info" | awk -F"|" '{printf "%.0f\n",$4*100}'`

		if [[ "$process_use_rate" -gt "75" || "$dynamic_use_rate" -gt "75" || "$dynamic_peak_rate" -gt "75" || "$shared_use_rate" -gt "75" ]]; then
			wResult "ERROR" db_total_memory
		else
			wResult "NORMAL" db_total_memory
		fi
		wDetail "$db_total_memory_detail" db_total_memory
}


get_db_memory_transaction(){
	wResult "NORMAL" db_memory_transaction
	echo -e "#################  超大内存会话检查  #################"
	db_memory_transaction_detail=`vsql -W $PGPASSWORD --pset=pager=off -c "with t1 as (select sessid, sum(totalsize) totalsize, sum(usedsize) usedsize from gs_session_memory_detail group by sessid),
	t2 as (select sessid,contextname,totalsize,row_number() over(partition by sessid order by totalsize desc) ranks from gs_session_memory_detail)
	select a.sessionid, a.datname, a.usename, a.application_name, a.client_addr, pg_size_pretty(t1.totalsize) total_size,
	pg_size_pretty(t1.usedsize) used_size,t2.contextname as max_size_context, pg_size_pretty(t2.totalsize) as context_size,a.query
	from pg_stat_activity a, t1, t2
	where a.sessionid = split_part(t1.sessid,'.',2)
	and t1.sessid=t2.sessid
	and t2.ranks=1
	and t1.totalsize>209715200
	order by t1.totalsize desc;"`

	db_memory_transaction_result=$(getSQLResult "$db_memory_transaction_detail")

	if [ $db_memory_transaction_result'x' != 'x' ]; then
		wDetail "内存超过200MB的会话如下:\n$db_total_memory_detail" db_memory_transaction
		wResult "WARNING" db_memory_transaction
	else
		wDetail "暂无内存超过200MB的会话" db_memory_transaction
	fi

}


session_memory_larger_than_1G_count=''
get_session_memory_detail() {
	echo -e "#################  数据库进程检查  #################"
	session_memory_detail=`vsql -W $PGPASSWORD -c "select *, usedsize/1024/1024/1024  as used_size_GB from gs_session_memory_detail where (usedsize/1024/1024/1024)>=1 order by (usedsize/1024/1024/1024) desc;"`

	session_memory_larger_than_1G_count=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select count(*) from (select  usedsize/1024/1024/1024 as used_size_GB from gs_session_memory_detail where used_size_GB>=1)"`

	if [ $session_memory_larger_than_1G_count -ne 0 ];then
		wResult "ERROR" session_memory_larger_than_1G
	else
		wResult "NORMAL" session_memory_larger_than_1G
	fi

	wDetail "session_memory_larger_than_1G_count=$session_memory_larger_than_1G_count\n" session_memory_larger_than_1G
	wDetail "$session_memory_detail" session_memory_larger_than_1G
}



get_recent_db_log() {
	echo -e "#################  近期数据库日志检查  #################"
	if [[ -n "$db_log_dir" ]];then

		panic_log=`find $db_log_dir/*.log -type f -mtime -4 | xargs grep -iE 'panic:' | grep -v 'password authentication failed'| grep -v 'syntax error' |tail -500`
		fatal_log=`find $db_log_dir/*.log -type f -mtime -4 | xargs grep -E 'FATAL:' | grep -v 'password authentication failed'| grep -v 'syntax error' |tail -500`
		error_log=`find $db_log_dir/*.log -type f -mtime -4 | xargs grep -E 'ERROR:' | grep -v 'password authentication failed'| grep -v 'syntax error' |tail -500`

		wResult "NORMAL" recent_db_log

		if [[ $panic_log'x' != 'x' ]];then
			wResult "WARNING" recent_db_log
			wDetail "$panic_log\n" recent_db_log
		fi

		if [[ $error_log'x' != 'x' ]];then
			wResult "WARNING" recent_db_log
			wDetail "$error_log\n" recent_db_log
		fi

		if [[ $fatal_log'x' != 'x' ]];then
			wResult "FATAL" recent_db_log
			wDetail "$fatal_log\n" recent_db_log
		fi

		if [ ${#panic_log} -eq 0 ] && [ ${#error_log} -eq 0 ] && [ ${#fatal_log} -eq 0 ]; then
			wResult "NORMAL" recent_db_log
			wDetail "近期数据库日志中暂无报错信息\n" recent_db_log
		fi

	else
		wResult "UNKOWN" recent_db_log
		wDetail "没有数据库日志目录" recent_db_log
	fi
}

cache_hit_ratio_list=''
get_cache_hit_ratio() {
	echo -e "#################  缓存命中率检查  #################"
	cache_hit_ratio_detail_all=`vsql -W $PGPASSWORD -c "SELECT datname, blks_hit::numeric / (blks_read + blks_hit) AS ratio FROM pg_stat_database WHERE  datname NOT IN ('postgres', 'template0', 'template1') GROUP BY datname, blks_read, blks_hit HAVING (blks_read + blks_hit) > 0;"`
	# cache_hit_ratio_detail=`vsql -W ${PGPASSWORD} -c "select blks_hit::numeric / (blks_read + blks_hit ) as ratio from pg_stat_database where datname not in ('postgres','template0','template1') GROUP BY  blks_read, blks_hit HAVING (blks_read + blks_hit) > 0;"`
	# 使用awk来处理，使用两个SQL会出现展示结果与status不一致的问题
	cache_hit_ratio_list=$(echo "$cache_hit_ratio_detail_all"  | awk -F "|" 'NR > 2 {lines[NR] = $2} END {for (i = 3; i <= NR-2; i++) { gsub(/^[ \t]+|[ \t]+$/, "", lines[i]); print lines[i] } }')

	if [[ -n "$cache_hit_ratio_list" ]]; then
		for cache_hit_ratio in ${cache_hit_ratio_list[@]}
		do
			cache_hit_ratio=`echo "$cache_hit_ratio" | awk '{printf "%.0f\n",$1*100}'`
			# echo -e "$cache_hit_ratio"
			if [ `awk -v num1="$cache_hit_ratio" -v num2=90 'BEGIN{print(num1>num2)?"1":"0"}'` -eq 0 ]; then
				wResult "ERROR" cache_hit
			else
				wResult "NORMAL" cache_hit
			fi
		done

	else
		wResult "NORMAL" cache_hit
	fi
	wDetail "$cache_hit_ratio_detail_all" cache_hit
}

# pg_stat_statements的检查，遗留代码
db_extension_list=''
psstemp=0
pssdb=''
extension_list=''
get_db_extension(){
	echo -e "#################  插件检查  #################"
	wResult "NORMAL" db_extension

	spl_value=`vsql -W $PGPASSWORD -t -c "show shared_preload_libraries" | sed -n 's/.*\(pg_stat_statements\).*/\1/p'`


	if [[ $spl_value == 'pg_stat_statements' ]]; then


		for db_name in ${db_list[@]}
		do
			db_extension_detail=`vsql -W $PGPASSWORD $db_name -c "select current_database(),extname from pg_extension where extname ='pg_stat_statements'"`
			db_extension_list=$(getSQLResult "$db_extension_detail")
			# 后来添加
			extension_list=`vsql -W $PGPASSWORD $db_name -c "select current_database(),extname from pg_extension;"`

			wDetail "数据库 $db_name 插件列表如下\n $extension_list\n" db_extension

			if [[ $db_extension_list'x' != 'x' ]];then
				psstemp=1
				pssdb=$db_name
			fi
		done
	else
		for db_name in ${db_list[@]}
		do
			extension_list=`vsql -W $PGPASSWORD $db_name -c "select current_database(),extname from pg_extension;"`
			wDetail "数据库 $db_name 插件列表如下\n $extension_list\n" db_extension
		done
	fi
}


get_db_long_tranction(){
	echo -e "#################  长事务检查  #################"
	for db_name in ${db_list[@]}
	do
		long_tranction_list_detail=`vsql -W $PGPASSWORD $db_name -c "select * from pg_stat_activity where state<>'idle' and now()-xact_start > interval '30 min' and query <> 'WLM fetch collect info from data nodes' and datname = '$db_name' order by xact_start"`
		long_tranction_list=$(getSQLResult "$long_tranction_list_detail")
		if [[ $long_tranction_list'x' == 'x' ]];then
			wResult "NORMAL" db_long_tranction
			wDetail "数据库 $db_name 没有超过 30mins 的长事务\n$long_tranction_list_detail\n" db_long_tranction
		else
			wResult "WARNING" db_long_tranction
			wDetail "数据库 $db_name 存在超过 30mins 的长事务！！！\n$long_tranction_list_detail\n" db_long_tranction
		fi
	done
}


get_db_slow_sql(){
	echo -e "#################  慢SQL检查  #################"
	slow_sql_list_detail=''
	tip_str='1s'
	if [ $psstemp -eq 1 ];then
		slow_sql_list_detail=`vsql -W $PGPASSWORD -d $pssdb -c  "select pg_get_userbyid(stat.userid) as userid,db.datname,stat.calls,stat.total_time/stat.calls as per_time,stat.query from pg_stat_statements stat left outer join pg_database db on stat.dbid=db.oid  where db.datname not in ('postgres','template0','template1') and per_time >1000 and pg_get_userbyid(stat.userid) != 'vbadmin' order by per_time desc"`
	else
		slow_sql_list_detail=`vsql -W $PGPASSWORD -c "select datname,usename,query,xact_start,now() - xact_start xact_duration,query_start,now() - query_start query_duration,STATE from pg_stat_activity  where STATE <> 'idle' and datname not in ('postgres','template0','template1') and now()-query_start > interval '5 SECOND' order by now() - query_start desc limit 10"`
		wDetail "没有安装pg_stat_statements，只能查询当前执行超过5s的慢语句" db_slow_sql
		tip_str='5s'
	fi

	slow_sql_list=$(getSQLResult "$slow_sql_list_detail")

	if [[ $slow_sql_list'x' == 'x' ]];then
		wResult "NORMAL" db_slow_sql
		wDetail "No SQL running more then $tip_str！\n$slow_sql_list_detail" db_slow_sql
	else
		wResult "WARNING" db_slow_sql
		wDetail "`echo "$slow_sql_list_detail"`" db_slow_sql
	fi
}



########################## 3. 数据库参数检查
get_config_file() {
	echo -e "#################  配置文件检查  #################"
	if [ -f $PGDATA/pg_hba.conf ];then
		echo "----->>>---->>>  pg_hba.conf : ">>$result_dir/db_config_detail
		grep '^\ *[a-z]' $PGDATA/pg_hba.conf|awk -F "#" '{print $1}'>>$result_dir/db_config_detail
	fi

	if [ -f $PGDATA/postgresql.conf ];then
		echo "----->>>---->>>  postgresql.conf: ">>$result_dir/db_config_detail
		grep '^\ *[a-z]' $PGDATA/postgresql.conf|awk -F "#" '{print $1}'>>$result_dir/db_config_detail
	fi

	if [ -f $PGDATA/postgresql.base.conf ];then
		echo "----->>>---->>>  postgresql.base.conf : ">>$result_dir/db_config_detail
		grep '^\ *[a-z]' $PGDATA/postgresql.base.conf|awk -F "#" '{print $1}'>>$result_dir/db_config_detail
	fi

	if [ -f $PGDATA/postgresql.auto.conf ];then
		echo "----->>>---->>>  postgresql.auto.conf : ">>$result_dir/db_config_detail
		grep '^\ *[a-z]' $PGDATA/postgresql.auto.conf|awk -F "#" '{print $1}'>>$result_dir/db_config_detail
	fi
}

get_db_role_setting() {
	echo -e "#################  定制参数检查  #################"
	wDetail "----->>>---->>>  用户或数据库级别定制参数: " db_role_setting
	wDetail "`vsql -W $PGPASSWORD -c "select * from pg_db_role_setting"`" db_role_setting
}

max_connections=''
listen_addresses=''
session_timeout=''
get_db_conn_param() {
	echo -e "#################  连接参数检查  #################"
	## 连接数过小
	if [[ -n "$db_log_dir" ]];then
		too_many_clients_err_count=`find $db_log_dir/*.log -type f -mtime -4 | xargs grep "too many clients" | wc -l`
	else
		wDetail "没有数据库日志目录!!!" db_conn_param
	fi


	# 连接数过大
	max_connections_detail=`vsql -W $PGPASSWORD -c "select setting from pg_settings where name ='max_connections'"`
	max_connections_info=$(getSQLResult "$max_connections_detail")
	max_connections=`echo "$max_connections_info" | sed s/[[:space:]]//g`

	if [[ "$too_many_clients_err_count" -gt 0 ]]; then
		wResult "WARNING" db_conn_param
		wDetail "max_connections设置过小，数据库日志出现连接数不够的情况，请检查!!!" db_conn_param
	fi

	total_mem=`grep MemTotal /proc/meminfo | awk '{ print $2}'`
	if [ `awk 'BEGIN{print ("'$max_connections'"*4096-"'$total_mem'"/2)}'` -gt 0 ];then
		wResult "WARNING" db_conn_param
		wDetail "根据内存大小检测，max_connections 连接数设置过大。" db_conn_param
	else
		wResult "NORMAL" db_conn_param
		wDetail "根据内存大小检测，max_connections 连接数设置属于合理范围。" db_conn_param
	fi
	wDetail "$max_connections_detail" db_conn_param
}

enable_memory_limit=''
max_process_memory=''
wal_buffers=''
sb_percent=''
ecs_percent=''
shared_buffers=''
effective_cache_size=''
get_db_mem_param() {
	echo -e "#################  内存参数检查  #################"
	enable_memory_limit=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name ='enable_memory_limit'" | sed s/[[:space:]]//g`


	# 16MB≤ wal_buffers ≤1GB
	wal_buffers=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select nvl(substring(unit,'[0-9]'),1)::int*setting::int  from pg_settings where name in ('wal_buffers')"`

	# maintenance_work_mem ≤ 物理内存* 0.15 / autovacuum_max_workers
	maintenance_work_mem=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select nvl(substring(unit,'[0-9]'),1)::int*setting::int  from pg_settings where name in ('maintenance_work_mem')"`
	autovacuum_max_workers=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select nvl(substring(unit,'[0-9]'),1)::int*setting::int  from pg_settings where name in ('autovacuum_max_workers')"`

	# mem_total=`grep MemTotal /proc/meminfo | awk '{print $2}'`

	# 10% ≤ shared_buffers ≤ 40%
	shared_buffers_detail=`vsql -W $PGPASSWORD -c "select nvl(substring(unit,'[0-9]'),1)::int*setting::int  from pg_settings where name in ('shared_buffers')"`
	shared_buffers=$(getSQLResult "$shared_buffers_detail")
	sb_percent=`awk -v x="$shared_buffers" -v y="$mem_total" 'BEGIN{printf ("%.2f\n",x/y)}'`
	wDetail "=========== shared_buffers ===========\n" db_mem_param
	# if [ $shared_buffers -gt $mem_total ] ; then
	#     wDetail "shared_buffers : ${shared_buffers} 配置应大于内存总数为 ${mem_total} KB。\n" db_mem_param
	#     wResult "WARNING" db_mem_param
	# else
	#     if (( $(echo "$sb_percent < 0.10" | bc -l) )); then
	#       wDetail "shared_buffers配置过小为 ${shared_buffers} KB, 建议增加 shared_buffers。\n" db_mem_param
	#       wResult "WARNING" db_mem_param
	#     elif (( $(echo "$sb_percent > 0.40" | bc -l) )); then
	#       wDetail "shared_buffers 配置过大。\n$shared_buffers_detail\n" db_mem_param
	#       wResult "WARNING" db_mem_param
	#     else
	#       wDetail "shared_buffers 配置合理。\n$shared_buffers_detail\n" db_mem_param
	#       wResult "NORMAL" db_mem_param
	#     fi
	# fi
	if (( shared_buffers > mem_total )); then
		wDetail "shared_buffers : $shared_buffers 配置应大于内存总数为 $mem_total KB。\n" db_mem_param
		wResult "WARNING" db_mem_param
	else
		# 将 sb_percent 转换为整数以进行比较
		sb_percent_int=$(awk "BEGIN {print int($sb_percent * 100)}")

		if (( sb_percent_int < 10 )); then
			wDetail "shared_buffers配置过小为 $shared_buffers KB, 建议增加 shared_buffers。\n" db_mem_param
			wResult "WARNING" db_mem_param
		elif (( sb_percent_int > 40 )); then
			wDetail "shared_buffers 配置过大。\n$shared_buffers_detail\n" db_mem_param
			wResult "WARNING" db_mem_param
		else
			wDetail "shared_buffers 配置合理。\n$shared_buffers_detail\n" db_mem_param
			wResult "NORMAL" db_mem_param
		fi
	fi
	# TODO: 完善 max_process_memory 与 wal_buffers
	max_process_memory=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select nvl(substring(unit,'[0-9]'),1)::int*setting::int  from pg_settings where name in ('max_process_memory')"`
	# wDetail "=========== max_process_memory ===========\n" db_mem_param
	mpm_percent=`awk -v x="$max_process_memory" -v y="$mem_total" 'BEGIN{printf ("%.2f\n",x/y)}'`


	effective_cache_size=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select nvl(substring(unit,'[0-9]'),1)::int*setting::int from pg_settings where name in ('effective_cache_size')"`
	#ecs_percent=`echo "scale=2;$effective_cache_size/$mem_total"|bc`
	ecs_percent=`awk -v x="$effective_cache_size" -v y="$mem_total" 'BEGIN{printf ("%.2f\n",x/y)}'`
	wDetail "=========== effective_cache_size ===========\n" db_mem_param
	# if [[ $effective_cache_size > $mem_total ]] ; then
	#     wDetail "effective_cache_size 配置大于内存总数为 ${effective_cache_size} KB\n" db_mem_param
	#     wResult "WARNING" db_mem_param
	# else
	#     if (( $(echo "$ecs_percent < 0.6" | bc -l) )); then
	#       wDetail "effective_cache_size 配置过小${effective_cache_size} KB, 建议增加 effective_cache_size\n" db_mem_param
	#       wResult "WARNING" db_mem_param
	#   elif (( $(echo "$ecs_percent > 0.8" | bc -l) )); then
	#       wDetail "effective_cache_size 配置过大${effective_cache_size} KB" db_mem_param
	#       wResult "WARNING" db_mem_param
	#   else
	#       wDetail "effective_cache_size 配置合理\n" db_mem_param
	#       mem_res=$(cat "${result_dir}/db_mem_param_result")
	#       if [[ "${mem_res}" == "WARNING" ]]; then
	#          wResult "WARNING" db_mem_param
	#       elif [[ "${mem_res}" == "NORMAL" ]]; then
	#          wResult "NORMAL" db_mem_param
	#       fi
	#    fi
	# fi
	if (( effective_cache_size > mem_total )); then
		wDetail "effective_cache_size 配置大于内存总数为 $effective_cache_size KB\n" db_mem_param
		wResult "WARNING" db_mem_param
	else
		# 将 ecs_percent 转换为整数以进行比较
		ecs_percent_int=$(awk "BEGIN {print int($ecs_percent * 100)}")

		if (( ecs_percent_int < 60 )); then
			wDetail "effective_cache_size 配置过小$effective_cache_size KB, 建议增加 effective_cache_size\n" db_mem_param
			wResult "WARNING" db_mem_param
		elif (( ecs_percent_int > 80 )); then
			wDetail "effective_cache_size 配置过大$effective_cache_size KB" db_mem_param
			wResult "WARNING" db_mem_param
		else
			wDetail "effective_cache_size 配置合理\n" db_mem_param
			mem_res=$(cat "$result_dir/db_mem_param_result")
			if [[ "$mem_res" == "WARNING" ]]; then
				wResult "WARNING" db_mem_param
			elif [[ "$mem_res" == "NORMAL" ]]; then
				wResult "NORMAL" db_mem_param
			fi
		fi
	fi
	wDetail "shared_buffers_percent=$sb_percent\neffective_cache_size_percent=$ecs_percent\nshared_buffers=$shared_buffers\neffective_cache_size=$effective_cache_size" db_mem_param
}

wal_keep_segments=''
checkpoint_timeout=''
get_db_xlog_param() {
	echo -e "#################  xlog参数检查  #################"
	wal_keep_segments=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'wal_keep_segments'"`
	checkpoint_timeout=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'checkpoint_timeout'"`

	if [[ $wal_keep_segments'x' != 'x' ]]&&[[ $checkpoint_timeout'x' != 'x' ]]&&[[ $archive_mode'x' != 'x' ]];then
		tmpstr=`echo $checkpoint_timeout | awk '{print substr($0,length($0)-2),3}' | awk '{print $1}'`

		if [[ $tmpstr'x' == 'minx' ]];then
			vcheckpoint=`echo $checkpoint_timeout|sed 's/min//g'`
			my_checkpoint=`awk 'BEGIN{print("'$vcheckpoint'"*'60')}'`
		else
			my_checkpoint=`echo $checkpoint_timeout`
		fi

		if [ $my_checkpoint -lt 900 ]||([ $wal_keep_segments -lt 128 ]||[ $wal_keep_segments -gt 1024 ])||[[ $archive_mode'x' != 'onx' ]];then
			wResult "WARNING" db_xlog_param
		else
			wResult "NORMAL" db_xlog_param
		fi
	else
		wResult "UNKOWN" db_xlog_param
		wDetail "数据库参数wal_keep_segments，checkpoint_timeout，archive_mode 中存在参数没有设置！！\n" db_xlog_param
	fi

	wDetail "wal_keep_segments=$wal_keep_segments\ncheckpoint_timeout=$checkpoint_timeout\narchive_mode=$archive_mode" db_xlog_param
}

password_effect_time=''
password_force_alter=''
failed_login_attempts=''

get_db_passwd_param() {
	# password_effect_time=36500
	# password_force_alter=off
	# failed_login_attempts≥10
	echo -e "#################  密码参数检查  #################"
	password_effect_time=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'password_effect_time'")
	# build版本大于5或者等于5并且patch大于等于75才检查
	if [ "$build_version" -gt "5" ] || { [ "$build_version" -eq "5" ] && [ "$five_version" -ge "75" ]; }; then
		password_force_alter=$(vsql -W "$PGPASSWORD" --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'password_force_alter'")
	else
		password_force_alter='G100版本低于2.2 Build5.75，不进行该参数检查'
	fi
	failed_login_attempts=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'failed_login_attempts'"`

	if [[ $password_effect_time'x' != 'x' ]]&&[[ $password_force_alter'x' != 'x' ]]&&[[ $failed_login_attempts'x' != 'x' ]];then
		if [ $password_effect_time -ne 36500 ]||[ $failed_login_attempts -lt 10 ]||[[ $password_force_alter'x' != 'offx' ]];then
			if [[ $password_force_alter == 'G100版本低于2.2 Build5.75，不进行该参数检查' ]];then
				wResult "NORMAL" db_passwd_param
			else
				wResult "WARNING" db_passwd_param
			fi
		elif [ $password_effect_time -lt 365 ];then
			wResult "FATAL" db_passwd_param
		else
			wResult "NORMAL" db_passwd_param
		fi
	else
		wResult "WARNING" db_passwd_param
		wDetail "数据库参数password_effect_time，password_force_alter，或者failed_login_attempts中存在参数没有设置！！\n" db_passwd_param
	fi

	wDetail "password_effect_time=$password_effect_time\npassword_force_alter=$password_force_alter\nfailed_login_attempts=$failed_login_attempts" db_passwd_param
}

autovacuum_max_workers=''
autovacuum=''
autovacuum_mode=''
get_db_autoacuum_param_check() {
	echo -e "#################  autovacuum参数检查  #################"
	autovacuum_max_workers=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'autovacuum_max_workers'"`
	autovacuum=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'autovacuum'"`
	autovacuum_mode=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'autovacuum_mode'"`

	if [[ $autovacuum_max_workers'x' != 'x' ]]&&[[ $autovacuum'x' != 'x' ]]&&[[ $autovacuum_mode'x' != 'x' ]];then
		if ([ $autovacuum_max_workers -lt 5 ]||[ $autovacuum_max_workers -gt 12 ])||[[ $autovacuum'x' != 'onx' ]]||[[ $autovacuum_mode'x' != 'mixx' ]];then
			wResult "WARNING" db_autoacuum_param
		else
			wResult "NORMAL" db_autoacuum_param
		fi
	else
		wResult "UNKOWN" db_autoacuum_param
		wDetail "数据库参数autovacuum_max_workers，autovacuum，或者autovacuum_mode中有些没有设置！！\n" db_autoacuum_param
	fi

	wDetail "autovacuum_max_workers=$autovacuum_max_workers\nautovacuum=$autovacuum\nautovacuum_mode=$autovacuum_mode" db_autoacuum_param
}

query_dop=''
get_db_query_dop() {
	echo -e "#################  并行参数检查  #################"
	query_dop=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'query_dop'"`
	wDetail "query_dop=$query_dop" db_query_dop
}

logging_collector=''
log_rotation_age=''
log_statement=''
log_min_messages=''
get_db_log_param_check() {
	echo -e "#################  log参数检查  #################"
	logging_collector=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'logging_collector'"`
	log_rotation_age=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'log_rotation_age'"`
	log_statement=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'log_statement'"`
	log_min_messages=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'log_min_messages'"`


	if [[ $logging_collector'x' != 'x' ]]&&[[ $log_rotation_age'x' != 'x' ]]&&[[ $log_statement'x' != 'x' ]]&&[[ $log_min_messages'x' != 'x' ]];then
		tmpstr=`echo $log_rotation_age|awk '{print substr($0,length($0)),1}'|awk '{print $1}'`

		if [[ $tmpstr'x' == 'dx' ]];then
			vlog_rotation_age=`echo $log_rotation_age|sed 's/d//g'`
			my_log_rotation=`awk 'BEGIN{print("'$log_rotation_age'"*'1440')}'`
		else
			my_log_rotation=`echo $log_rotation_age`
		fi

		if ([ $my_log_rotation -ne 1440 ]||[[ $log_statement'x' != 'ddlx' ]]||[[ $log_min_messages'x' != 'warningx' ]])&&[[ $logging_collector'x' == 'onx' ]];then
			wResult "WARNING" db_log_param
		elif [[ $logging_collector'x' != 'onx' ]];then
			wResult "FATAL" db_log_param
		else
			wResult "NORMAL" db_log_param
		fi
	else
		wResult "UNKOWN" db_log_param
		wDetail "数据库参数 logging_collector，log_rotation_age，log_statement, 或者 log_min_messages 中有些没有设置！！\n" db_log_param
	fi

	wDetail "logging_collector=$logging_collector\nlog_rotation_age=$log_rotation_age\nlog_statement=$log_statement\nlog_min_messages=$log_min_messages" db_log_param
}


temp_file_limit=''
get_db_temp_file_limit() {
	# temp_file_limit ≤ 100GB ，不可为-1
	echo -e "#################  临时文件参数检查  #################"
	temp_file_limit=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'temp_file_limit'"`
	echo -e "temp_file_limit=$temp_file_limit" >>$result_dir/db_temp_file_limit_detail
}




##########################4. 容量资源检查

get_db_databases_size() {
	echo -e "#################  数据库容量检查  #################"
	# `vsql -W ${PGPASSWORD} --pset=pager=off -q -A -t -c "select datname,pg_size_pretty(pg_database_size(datname)) as db_size from pg_database"`
	db_databases_size_info=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select datname,pg_size_pretty(pg_database_size(datname)) as db_size from pg_database"`
	wDetail "$db_databases_size_info\n" db_databases_size
}


get_db_table_fragment() {
	echo -e "#################  表碎片检查  #################"
	for db_name in ${db_list[@]}
	do
		table_fragment_detail=`vsql -W $PGPASSWORD $db_name -c "select current_database(), schemaname, tblname,real_size,bloat_size,bloat_pct
		from (
			SELECT current_database(), schemaname, tblname, bs*tblpages AS real_size,
			(tblpages-est_tblpages)*bs AS extra_size,
			CASE WHEN tblpages - est_tblpages > 0
			THEN 100 * (tblpages - est_tblpages)/tblpages::float
			ELSE 0
			END AS extra_pct, fillfactor,
			CASE WHEN tblpages - est_tblpages_ff > 0
			THEN (tblpages-est_tblpages_ff)*bs
			ELSE 0
			END AS bloat_size,
			CASE WHEN tblpages - est_tblpages_ff > 0
			THEN 100 * (tblpages - est_tblpages_ff)/tblpages::float
			ELSE 0
			END AS bloat_pct
			-- , tpl_hdr_size, tpl_data_size, (pst).free_percent + (pst).dead_tuple_percent AS real_frag -- (DEBUG INFO)
			FROM (
				SELECT ceil( reltuples / ( (bs-page_hdr)/tpl_size ) ) + ceil( toasttuples / 4 ) AS est_tblpages,
				ceil( reltuples / ( (bs-page_hdr)*fillfactor/(tpl_size*100) ) ) + ceil( toasttuples / 4 ) AS est_tblpages_ff,
				tblpages, fillfactor, bs, tblid, schemaname, tblname, heappages, toastpages, is_na
				-- , tpl_hdr_size, tpl_data_size, pgstattuple(tblid) AS pst -- (DEBUG INFO)
				FROM (
					SELECT
					( 4 + tpl_hdr_size + tpl_data_size + (2*ma)
					- CASE WHEN tpl_hdr_size%ma = 0 THEN ma ELSE tpl_hdr_size%ma END
					- CASE WHEN ceil(tpl_data_size)::int%ma = 0 THEN ma ELSE ceil(tpl_data_size)::int%ma END
				) AS tpl_size, bs - page_hdr AS size_per_block, (heappages + toastpages) AS tblpages, heappages,
				toastpages, reltuples, toasttuples, bs, page_hdr, tblid, schemaname, tblname, fillfactor, is_na
				-- , tpl_hdr_size, tpl_data_size
				FROM (
					SELECT
					tbl.oid AS tblid, ns.nspname AS schemaname, tbl.relname AS tblname, tbl.reltuples,
					tbl.relpages AS heappages, coalesce(toast.relpages, 0) AS toastpages,
					coalesce(toast.reltuples, 0) AS toasttuples,
					coalesce(substring(
						array_to_string(tbl.reloptions, ' ')
						FROM 'fillfactor=([0-9]+)')::smallint, 100) AS fillfactor,
						current_setting('block_size')::numeric AS bs,
						CASE WHEN version()~'mingw32' OR version()~'64-bit|x86_64|ppc64|ia64|amd64|aarch64' THEN 8 ELSE 4 END AS ma,
						24 AS page_hdr,
						23 + CASE WHEN MAX(coalesce(s.null_frac,0)) > 0 THEN ( 7 + count(s.attname) ) / 8 ELSE 0::int END
						+ CASE WHEN bool_or(att.attname = 'oid' and att.attnum < 0) THEN 4 ELSE 0 END AS tpl_hdr_size,
						sum( (1-coalesce(s.null_frac, 0)) * coalesce(s.avg_width, 0) ) AS tpl_data_size,
						bool_or(att.atttypid = 'pg_catalog.name'::regtype)
						OR sum(CASE WHEN att.attnum > 0 THEN 1 ELSE 0 END) <> count(s.attname) AS is_na
						FROM pg_attribute AS att
						JOIN pg_class AS tbl ON att.attrelid = tbl.oid
						JOIN pg_namespace AS ns ON ns.oid = tbl.relnamespace
						LEFT JOIN pg_stats AS s ON s.schemaname=ns.nspname
						AND s.tablename = tbl.relname AND s.inherited=false AND s.attname=att.attname
						LEFT JOIN pg_class AS toast ON tbl.reltoastrelid = toast.oid
						WHERE NOT att.attisdropped
						AND tbl.relkind in ('r','m') AND s.schemaname <> 'pg_catalog' AND s.schemaname <> 'information_schema' AND s.schemaname <> 'squeeze'
						GROUP BY tbl.oid,ns.nspname,tbl.relname,tbl.reltuples,tbl.relpages,toast.relpages,toast.reltuples,fillfactor,bs,ma
						ORDER BY ns.nspname,tbl.relname
					) AS s
				) AS s2
			) AS s3
		) AS last_res
		WHERE real_size>2147483648 and bloat_pct>50
		ORDER BY bloat_size desc;"`
		table_fragment_list=$(getSQLResult "$table_fragment_detail")

		if [[ $table_fragment_list'x' == 'x' ]];then
			wResult "NORMAL" db_table_fragment
			wDetail "数据库 $db_name 不存在表膨胀\n$table_fragment_detail\n" db_table_fragment
		else
			wResult "WARNING" db_table_fragment
			wDetail "数据库 $db_name 存在膨胀，膨胀率超过50%且表大小超过2GB的表！\n $table_fragment_detail" db_table_fragment
		fi
	done
}

table_count=0
get_db_table_count() {
	echo -e "#################  表数量检查  #################"
	for db_name in ${db_list[@]}
	do
		table_count_in_db=`vsql -W $PGPASSWORD -d $db_name -q -A -t -c "select count(*) from pg_tables where schemaname not in (
'audit','blockchain','cstore','db4ai','dbe_perf','dbe_pldebugger','dbe_pldeveloper','dbe_sql_util','dbms_alert','dbms_application_info','dbms_assert','dbms_job','dbms_lob','dbms_lock','dbms_pipe','dbms_profiler_proctable','dbms_random','dbms_rowid','dbms_scheduler','dbms_session','dbms_utility','dbms_xplan','pkg_service','snapshot','sqladvisor','sys','wmsys','xmltype'
)"`
		table_count=$((table_count + table_count_in_db))
	done
	if [[ $table_count -gt 10000 ]];then
		wResult "WARNING" db_table_count
		wDetail "当前表数量为 $table_count，请留意statscollector线程带来的IO压力\n实例中表数量非常多时，autovacuum频繁触发，会占用一定的IO。推荐创建tmpfs内存盘并指派stats_temp_directory到挂载的路径上。" db_table_count
	else
		wResult "NORMAL" db_table_count
		wDetail "当前表数量为 $table_count\n" db_table_count
	fi
}

get_db_idx_fragment() {
	wResult "NORMAL" db_idx_fragment
	echo -e "#################  索引碎片检查  #################"
	idx_sql="with idxstat as (
			select x.indexrelid,x.indrelid,
				sum((1 - stanullfrac)* stawidth) as datawidth,
				1-max(stanullfrac) as notnullfrac
			from (select indexrelid,indrelid,regexp_split_to_table(indkey::text,' ') attnum from pg_index) x, pg_attribute att, pg_statistic st
			where x.indrelid=att.attrelid
			and x.attnum=att.attnum
			and x.indrelid=st.starelid
			and st.starelkind='c'
			and x.attnum=st.staattnum
			group by x.indexrelid,x.indrelid),
		idxall as (
			select n.nspname as schemaname, c.relname as tablename, i.relname as iname,
			i.reltuples as itups, i.relpages as ipages,
				--索引页8kb,页头24字节,页尾16字节
				--每个索引指针4字节,元组头8字节,bitmap 4字节,Null字典4字节（索引字段无null值则为0）,元组数据字节数以 datawidth 估算
			(20 - idx.notnullfrac*4 + idx.datawidth) as tuplength,
			(coalesce(i.reltuples,0) * (20 - idx.notnullfrac*4 + idx.datawidth))/(8192-40) as iotta
			from idxstat idx
			join pg_class c on c.oid = idx.indrelid
			join pg_class i on i.oid = idx.indexrelid
			left join pg_namespace n on n.oid = c.relnamespace
			where c.relkind in ('r', 'm')
			and i.relkind in ('i', 'i'))
		select
		current_database() as db, schemaname, tablename, iname, itups, ipages, round(iotta,2) iotta,
		case when ipages <= iotta then 0.0 else round((ipages-iotta)/ipages,2) end as ibloat,
		case when ipages <= iotta then 0 else round(ipages-iotta,2) end as wastedipages,
		case when ipages <= iotta then 0 else ceil(8192*(ipages-iotta)) end as wastedisize,
		case when ipages <= iotta then '0 bytes' else ceil(8192*(ipages-iotta)) || ' bytes' end as wastedibytes
		from idxall
		where wastedisize>=2147483648  --膨胀空间大于2GB
		and ibloat>=0.6    --膨胀比例大于0.6
		order by wastedisize desc limit 5;"

	for db_name in ${db_list[@]}
	do
		idx_fragment_detail=`vsql -W $PGPASSWORD $db_name -c "$idx_sql"`
		idx_fragment_end=`echo "$idx_fragment_detail" | awk 'NR > 3 {print prev} {prev=$0}'`

		if [[ $idx_fragment_end'x' != 'x' ]];then
		#2147483648
			# idx_final=`echo "$idx_fragment_end"|tail -1|awk '{print $(NF-1)}'`
			wResult "ERROR" db_idx_fragment
			wDetail "数据库 $db_name 存在浪费字节数大于2G的索引\n $idx_fragment_detail\n" db_idx_fragment
		else
			wDetail "数据库 $db_name 暂无索引浪费字节数超过2G\n" db_idx_fragment
		fi
	done

}

# TODO: 日志目录使用率过高，格式化操作
db_log_dir_size=''
# db_xlog_size=''
get_db_log_dir_usage_rate() {
	echo -e "#################  日志目录使用率过高检查  #################"

	# 日志目录总量大小超过 10G (10737418240)
	if [[ -n "$db_log_dir" ]];then
		db_log_dir_size=`du -sb $db_log_dir | awk '{print $1}'`
		# db_xlog_size=`du -sb "$PGDATA/pg_xlog" |awk '{print $1}'`
		if [[ $db_log_dir_size -gt 10737418240 ]]; then
			wResult "ERROR" db_log_dir_usage
			wDetail "数据库日志目录: $db_log_dir\n数据库日志目录总量大小超过10G。\n数据库日志大小=$db_log_dir_size" db_log_dir_usage
		else
			wResult "NORMAL" db_log_dir_usage
			wDetail "数据库日志目录: $db_log_dir\n数据库日志目录大小正常。\n数据库日志大小=$db_log_dir_size" db_log_dir_usage
		fi

		log_file_list=$(find $db_log_dir -name "*.log*" -type f -exec du -sb {} + | sort -nr | awk '{print $2}' | head -5)
		# 取出数据库日志目录下最大的5个日志文件
		wDetail "数据库日志目录下最大的5个日志文件如下:" db_log_dir_usage
		for log_file in ${log_file_list[@]}
		do
			wDetail "`du -sh $log_file`" db_log_dir_usage
		done

	else
		wDetail "没有数据库日志目录。" db_log_dir_usage
	fi
}

get_db_xlog_check() {
	echo -e "#################  xlog日志检查  #################"
	check_dir=''
	if [[ -d "$archive_dir" ]];then
		check_dir=$archive_dir
	else
		check_dir="$PGDATA/pg_xlog"
		wDetail "本地归档目录不存在,因此查询在线xlog目录$check_dir" db_xlog_check
	fi

	check_dir_size=`du -sb $check_dir | awk '{print $1}'`
	if [[ $check_dir_size -gt 107374182400 ]];then
		wResult "WARNING" db_xlog_check
		wDetail "检查的归档或xlog目录大于100GB，大小为$check_dir_size，为避免巡检大目录对数据库服务器有性能影响，xlog日志的检查请DBA手动检查" db_xlog_check
	else
		wal_num_all_detail=`ls -lh --time-style="+%Y%m%d" "$check_dir" | grep '^-' | awk '{x[$6]++;} END{for(i in x) print(i "|" x[i])}'`

		if [[ -n $wal_num_all_detail ]];then
			wal_num_info_arr=`echo "$wal_num_all_detail" | awk -F"|" '{print $2}' | sed s/[[:space:]]//g`

			let max_wal_num=${wal_num_info_arr[0]}
			let min_wal_num=$max_wal_num
			for wal_num in ${wal_num_info_arr[@]}
			do
				if [ $wal_num -gt $max_wal_num ];then
					max_wal_num=$wal_num
				fi
				if [ $wal_num -lt $min_wal_num ];then
					min_wal_num=$wal_num
				fi
			done

			the_multiple=`awk -v x="$max_wal_num" -v y="$min_wal_num" 'BEGIN{printf x/y}' | awk 'BEGIN{FS="."}{print $1}'`

			if [[ $the_multiple -gt 3 ]];then
				wResult "WARNING" db_xlog_check
				wDetail "xlog 日志数量，最大一天是最小一天的3倍以上！！！" db_xlog_check
			else
				wResult "NORMAL" db_xlog_check
			fi
			wDetail "day_id| wal_num_all" db_xlog_check
			wDetail "$wal_num_all_detail" db_xlog_check
		else
			wResult "UNKOWN" db_xlog_check
			wDetail "无法成功查询$check_dir目录下的xlog日志" db_xlog_check
		fi
	fi
}


db_tbs_usage_rate_flag='false'
get_db_tbs_usage_rate() {
	echo -e "#################  表空间使用率过高检查  #################"
	db_tbs_info_list=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c '\db' | grep -vi 'pg_default' | grep -v 'pg_global'`
	wResult "NORMAL" db_tbs_usage_rate

	for db_tbs_info in ${db_tbs_info_list[@]}
	do
		db_tbs_name=`echo "$db_tbs_info" | awk -F'|' '{print $1}'`
		db_tbs_absolute_path=`echo "$db_tbs_info" | awk -F'|' '{print $3}'`


		if [[ "x"$db_tbs_absolute_path =~ ^x\/.* ]];then
			db_tbs_usage_rate_flag=`df -h $db_tbs_absolute_path |tail -n 1| grep -v "Filesystem"|sed 's/%//'|awk '{if($5>90) print "true"; else print "false"}'`

		else
			db_tbs_usage_rate_flag=`df -h $PGDATA/pg_location/$db_tbs_absolute_path |tail -n 1 | grep -v "Filesystem"|sed 's/%//'|awk '{if($5>90) print "true"; else print "false"}'`
		fi

		if [ $db_tbs_usage_rate_flag'x' == 'truex' ];then
			wResult "ERROR" db_tbs_usage_rate
		fi
		wDetail "表空间 $db_tbs_name 使用空间是否达到90%：$db_tbs_usage_rate_flag" db_tbs_usage_rate

	done
	sys_file_usage_rate=`df -h | grep -v "Filesystem"|sed 's/%//'|awk '{if($5>90) print $1}'`
	wDetail "使用率大于90%的磁盘有 :\n$sys_file_usage_rate\n详见：硬盘使用情况" db_tbs_usage_rate
}

db_dir_usage_rate_flag='false'
get_db_dir_usage_rate() {
	echo -e "#################  数据库目录使用过高  #################"
	db_dir_usage_rate_flag=`df -h $PGDATA | grep -v "Filesystem"|sed 's/%//'|awk '{if($5>=80) print "true"; else print "false"}'`
	db_dir_usage_rate=`df -h $PGDATA`
	if [[ $db_dir_usage_rate_flag'x' == 'truex' ]];then
		wResult "ERROR" db_dir_usage_rate
		wDetail "数据目录使用率 超过(或等于)80%。\n详见：硬盘使用情况" db_dir_usage_rate
	elif [[ $db_dir_usage_rate_flag'x' == 'falsex' ]];then
		wResult "NORMAL" db_dir_usage_rate
		wDetail "数据目录使用率不超过80%。\n详见：硬盘使用情况" db_dir_usage_rate
	else
		wResult "UNKOWN" db_dir_usage_rate
		wDetail "没有获取到数据目录的相关信息。n详见：硬盘使用情况" db_dir_usage_rate
	fi

	wDetail "$db_dir_usage_rate" db_dir_usage_rate
}


backup_dir_usage_rate_flag='false'
get_backup_dir_usage_rate() {
	echo -e "#################  备份目录使用率过高检查  #################"
	backup_dir_usage_rate_flag=`df -h $BACKUP_DIR | grep -v "Filesystem"|sed 's/%//'|awk '{if($5>80) print "true"; else print "false"}'`
	dbackup_dir_usage_rate=`df -h $BACKUP_DIR`
	if [[ $backup_dir_usage_rate_flag'x' == 'truex' ]];then
		wResult "ERROR" backup_dir_usage
		wDetail "备份目录使用率超过80%。\n详见：硬盘使用情况" backup_dir_usage
	elif [[ $backup_dir_usage_rate_flag'x' == 'falsex' ]];then
		wResult "NORMAL" backup_dir_usage
		wDetail "备份目录使用率正常范围值。\n详见：硬盘使用情况" backup_dir_usage
	else
		wResult "UNKOWN" backup_dir_usage
		wDetail "没有获取到备份目录的相关信息。\n详见：硬盘使用情况" backup_dir_usage
	fi
	wDetail "$dbackup_dir_usage_rate" backup_dir_usage
}


data_dir_xlog_size=''
arvhice_dir_xlog_size=''
xlog_total_size=0
get_db_xlog_total_size() {
	echo -e "#################  数据库xlog总大小检查  #################"
	data_dir_xlog_size=$(du -s $PGDATA/pg_xlog | awk '{ print $1 }')
	xlog_total_size=$data_dir_xlog_size
	data_dir_xlog_size_format=`echo $data_dir_xlog_size | awk '{ split("K M G T", v); s=1; while($1>1024){ $1/=1024; s++ } printf "%.1f%s\n", $1, v[s] }'`
	wDetail "\n数据目录xlog日志大小如下：\n$data_dir_xlog_size_format   $PGDATA/pg_xlog\n" db_xlog_total_size
	archive_mode=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'archive_mode'"`
	if [ "$archive_mode" == "on" ]; then
		archive_command=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'archive_command'"`
		archive_dest=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name = 'archive_dest'"`

		if [ ${#archive_dest} -ne 0 ]; then
			archive_dir="$archive_dest"
			if [ -d "$archive_dir" ]; then
				arvhice_dir_xlog_size=$(du -s $archive_dir | awk '{ print $1 }')
				xlog_total_size=$(($xlog_total_size + $arvhice_dir_xlog_size))
				archive_dir_xlog_size_format=`echo $arvhice_dir_xlog_size | awk '{ split("K M G T", v); s=1; while($1>1024){ $1/=1024; s++ } printf "%.1f%s\n", $1, v[s] }'`
				wDetail "归档目录xlog日志大小如下：\n$archive_dir_xlog_size_format   $archive_dir\n" db_xlog_total_size
			else
				wDetail "未找到归档目录\n" db_xlog_total_size
			fi
		elif [ ${#archive_command} -ne 0 ]; then
			probackup_check=`echo "$archive_command"|grep -iE "pg_probackup|vb_probackup"`
			remote_check=`echo "$archive_command"|grep -iE "scp|remote-host"`
			if [[ -n "$remote_check" ]];then
				wDetail "归档配置了远程,故只检查数据目录xlog大小" db_xlog_total_size
			else
				if [[ -n "$probackup_check" ]]; then
					archive_dir=`echo "$archive_command" | awk 'BEGIN{FS="-B";}{sub("^[ ]*","",$2);print $2}' | awk '{print $1}' | sed 's/=//g' | sed 's/$/\/wal/'`
				else
					normal_backup_way=`echo "$archive_command"|grep -iE "%f|%p"`
					if [[ -n "$normal_backup_way" ]]; then
						archive_dir=`echo "$archive_command"|awk 'BEGIN{FS="%p";}{sub("^[ %p]*","",$2);sub("[ %f]*$","",$2);sub("/$","",$2);print $2}'`
					else
						wDetail "未找到归档目录\n" db_xlog_total_size
					fi
				fi

				if [ -d "$archive_dir" ]; then
					arvhice_dir_xlog_size=$(du -s $archive_dir | awk '{ print $1 }')
					xlog_total_size=$(($xlog_total_size + $arvhice_dir_xlog_size))
					archive_dir_xlog_size_format=`echo $arvhice_dir_xlog_size | awk '{ split("K M G T", v); s=1; while($1>1024){ $1/=1024; s++ } printf "%.1f%s\n", $1, v[s] }'`
					wDetail "归档目录xlog日志大小如下：\n$archive_dir_xlog_size_format   $archive_dir\n" db_xlog_total_size
				else
					wDetail "未找到归档目录\n" db_xlog_total_size
				fi
			fi
		fi

	else
		wDetail "未开启归档\n" db_xlog_total_size
	fi


	xlog_total_size_format=`echo $xlog_total_size | awk '{ split("K M G T", v); s=1; while($1>1024){ $1/=1024; s++ } printf "%.1f%s\n", $1, v[s] }'`
	if [ "$xlog_total_size" -gt 10485760 ];then
		if [ "$xlog_total_size" -gt 31457280 ];then

			wResult "ERROR" db_xlog_total_size
			sed -i "1s/^/xlog日志总大小为：$xlog_total_size_format\n/" "$result_dir/db_xlog_total_size_detail"

		else

			wResult "WARNING" db_xlog_total_size
			sed -i "1s/^/xlog日志总大小为：$xlog_total_size_format\n/" "$result_dir/db_xlog_total_size_detail"
		fi

	else
		wResult "Normal" db_xlog_total_size
		sed -i "1s/^/xlog日志总大小为：$xlog_total_size_format，相对较小\n/" "$result_dir/db_xlog_total_size_detail"
	fi

}


cbm_dir=''
get_db_cbm_dir_usage(){
	echo -e "#################  pg_cbm目录使用率过高检查  #################"
	cbm_dir="${PGDATA}/pg_cbm"
	if [[ -d "$cbm_dir" ]];then

		cbm_dir_size=$(du -s "${cbm_dir}" |awk -F ' ' '{print$1}') #KB
		cbm_dir_size_h=$(du -sh "${cbm_dir}" |awk -F ' ' '{print$1}')

		# local unit=$(echo "${cbm_dir_size}")

		if [[ "${cbm_dir_size}"  -gt "10485760" ]]; then #10GB
			if [[ "${cbm_dir_size}"  -gt "52428800" ]]; then #50GB
				if [[ "${cbm_dir_size}"  -gt "83886080" ]]; then #80GB
					wResult "FATAL" db_cbm_dir_usage
					wDetail "当前cbm目录大小为${cbm_dir_size_h},超80G !!!" db_cbm_dir_usage
				else
					wResult "ERROR" db_cbm_dir_usage
					wDetail "当前cbm目录大小为${cbm_dir_size_h},超50G !!!" db_cbm_dir_usage
				fi
			else
				wResult "WARNING" db_cbm_dir_usage
				wDetail "当前cbm目录大小为${cbm_dir_size_h},超10G !!!" db_cbm_dir_usage
			fi
		else
			wResult "NORMAL" db_cbm_dir_usage
			wDetail "当前cbm目录大小为${cbm_dir_size_h},状态正常" db_cbm_dir_usage
		fi
	else
			wResult "NORMAL" db_cbm_dir_usage
			wDetail "pg_cbm目录不存在,跳过该检查" db_cbm_dir_usage
	fi

}

########################## 5. 安全规范检查

soft_limit=''
hard_limit=''
opend_file_count=''
max_open_file_count=''
get_file_count_check() {
	echo -e "#################  文件数检查  #################"
	db_pid=`cat $PGDATA/postmaster.pid|head -1`
	proc_limits=`cat /proc/$db_pid/limits`
	soft_limit=`echo "$proc_limits" | grep -i "Max open files" | awk '{print $4}'`
	hard_limit=`echo "$proc_limits" | grep -i "Max open files" | awk '{print $5}'`

	if command -v lsof &> /dev/null; then
		opend_file_count=$(lsof -u $DB_USER | wc -l)
	else
		opend_file_count=$(ps -u $DB_USER -o pid= | xargs -I {} ls /proc/{}/fd 2>/dev/null | wc -l)
	fi

	max_open_file_count=`ulimit -n`

	wDetail "cat /proc/$db_pid/limits\n" file_count
	wDetail "$proc_limits\n" file_count
	wDetail "opend_file_count=$opend_file_count\nmax_open_file_count=$max_open_file_count" file_count
}

oom_risk_flag='false'
get_oom_risk_check() {
	echo -e "#################  OOM风险检查  #################"

	if [[ -n "$db_log_dir" ]]; then
		for log_file in `find $db_log_dir/*.log -type f -mtime -4`
		do
			OOM_INFO=`grep -iE "memory alloc failed|memory is temporarily unavailable|allocate memory|cannot fork|cannot create shared memory|failed to map segment"  $log_file | tail -200 | wc -l`
			if [ $OOM_INFO -gt 0 ]; then
				oom_risk_flag='true'
				wResult "ERROR" oom_risk_check
				wDetail "日志文件 $log_file 中存在 OOM 风险。\n" oom_risk_check
			else
				wResult "NORMAL" oom_risk_check
				wDetail "日志文件 $log_file 中没有 OOM 风险相关报错。\n" oom_risk_check
			fi
		done
	else
		wResult "UNKOWN" oom_risk_check
		wDetail "没有数据库日志目录 $db_log_dir" oom_risk_check
	fi

	wDetail "$OOM_INFO" oom_risk_check

}



# TODO: 还需进一步判断
keyword_obj_name_list=''
get_keyword_obj_name() {
	echo -e "#################  关键字对象名检查  #################"
	keyword_obj_name_detail=`vsql -W $PGPASSWORD  -c "with
	t0 as (select tableowner as owner, tablename table_name ,pg_get_tabledef(schemaname||'.'||table_name) ddls from pg_tables where tableowner<>'$DB_USER'),
	t1 as (select *,instr(ddls,'orientation',1,1) c0, instr(ddls,'\"',1,1) c1, instr(ddls,'\"',1,2) c2, instr(ddls,'\"',1,3) c3, instr(ddls,'\"',1,4) c4 from t0 ) ,
	t2 as (select owner, table_name,case when c0>c1 then substr(ddls,c1,c2-c1+1) else 'S' end as col1,case when c0>c3 then substr(ddls,c3,c4-c3+1) else '' end as col2 from t1 where c0>c1)
	select owner, table_name, col1, decode(col2,'S','',col2) from t2 where col1<>'S';"`
	keyword_obj_name_list=$(getSQLResult "$keyword_obj_name_detail")

	if [[ $keyword_obj_name_list'x' == 'x' ]];then
		wResult "NORMAL" keyword_obj
		wDetail "数据库表中没有使用关键字的列！！\n$keyword_obj_name_detail" keyword_obj
	else
		wResult "ERROR" keyword_obj
		wDetail "$keyword_obj_name_detail" keyword_obj
	fi
}


get_statistical_info_check() {
	echo -e "#################  统计信息检查  #################"
	for db_name in ${db_list[@]}
	do
		statistical_detail=`vsql -W $PGPASSWORD $db_name -c "select schemaname, relname,pg_size_pretty(total_size) as relation_total_size from (select schemaname,n_live_tup,relname, pg_total_relation_size(schemaname::varchar || '.' || relname::varchar) as total_size from pg_stat_user_tables where last_analyze is null and n_live_tup>=50 and schemaname not in ('dbe_pldeveloper','db4ai','dbms_alert')) where total_size > 0 order by total_size desc;"`
		statistical_list=$(getSQLResult "$statistical_detail")
		statistical_list_count=`echo "$statistical_list" | grep -Ev "^$" | wc -l`
		if [ $statistical_list_count -gt 0 ]; then
			# vacuum_status=`vsql -W ${PGPASSWORD} -t -c "vacuum ANALYZE;"`
			wResult "WARNING" statistical_info
			wDetail "数据库 $db_name 中共有 $statistical_list_count 张表没有执行统计analyze,请检查或根据情况手工执行 VACUUM ANALYZE 操作！\n $statistical_detail \n" statistical_info
		else
			wResult "NORMAL" statistical_info
			wDetail "数据库 $db_name 中表均已执行统计analyze\n" statistical_info
		fi
	done

}


get_language_env() {
	echo -e "#################  语言环境检查  #################"
	if [ -n "$enus_utf8_lang_env" ]; then
		wResult "NORMAL" language_env
		wDetail "默认语言环境是 en_US.UTF-8\n" language_env
	else
		wResult "WARNING" language_env
		wDetail "当前语言环境是 $language_env\n" language_env
	fi

	wDetail "language_env=$language_env" language_env
}

db_passwd_list=''
get_db_passwd_check() {
	echo -e "#################  数据库用户密码过期检查  #################"
	monsecond=2592000
	mytime=`date "+%Y-%m-%d %H:%M:%S"`
	db_passwd_detail=`vsql -W $PGPASSWORD -c "select rolname,rolvaliduntil from pg_authid order by rolvaliduntil"`
	db_passwd_list=$(getSQLResult "$db_passwd_detail")

	wResult "NORMAL" db_passwd_check

	for db_passwd_info in ${db_passwd_list[@]}
	do
		db_passwd_time=`echo "$db_passwd_info"|awk -F'|' '{print $2}'`

		if [[ $db_passwd_time'x' != 'x' ]] && [[ $db_passwd_time'x' != 'x-1' ]] ;then
			db_passwd_time=`echo "$db_passwd_time"|sed -n 's/\(^.*\)\([0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}\)\(.*$\)/\2/p'`
			mygap=$(($(date +%s -d "$db_passwd_time") - $(date +%s -d "$mytime")));
			if [ $mygap -lt $monsecond ];then
				wResult "WARNING" db_passwd_check
			fi
		fi
	done
	wDetail "$db_passwd_detail" db_passwd_check
}

db_superuser_auth_list=''
db_superuser_auth_count=''
db_superuser_auth_flag='false'
get_db_superuser_auth_check() {
	echo -e "#################  业务账号superuser权限检查  #################"
	db_superuser_auth_detail=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select rolname from pg_authid where rolsuper='t' and rolname not in ('$DB_USER','vbadmin');"`

	if [[ -n "$db_superuser_auth_detail" ]];then
		wResult "WARNING" db_superuser_auth_check
		wDetail "数据库非默认用户，为超级用户是否为超级用户的详细情况如下：\n$db_superuser_auth_detail" db_superuser_auth_check
	else
		wResult "NORMAL" db_superuser_auth_check
		wDetail "数据库非默认用户都不是超级用户。\n$db_superuser_auth_detail" db_superuser_auth_check
	fi
}



get_db_sql_inject_check() {
	echo -e "#################  SQL注入风险检查  #################"
	if [[ -n "$db_log_dir" ]];then
		exec_simple_query=`find $db_log_dir/*.log -type f -mtime -2 | xargs grep -iE "^[0-9]" | grep -i "exec_simple_query" |awk -F"," '{print $2" "$3" "$5" "$NF}'|sed 's/\:[0-9]*//g'|sort|uniq -c|sort -n -r`

		if [[ $exec_simple_query'x' == 'x' ]];then
			wResult "NORMAL" db_sql_inject_check
			wDetail "没有SQL注入风险！！" db_sql_inject_check
		else
			wResult "ERROR" db_sql_inject_check
			wDetail "exec_simple_query=\n$exec_simple_query" db_sql_inject_check
		fi
	else
		wResult "ERROR" db_sql_inject_check
		wDetail "没有开启数据库日志，无法通过日志检查SQL注入风险" db_sql_inject_check
	fi

}

idx_scan_list=''
get_db_unused_idx_check() {
	echo -e "#################  未使用索引检查  #################"
	idx_scan_detail=`vsql -W $PGPASSWORD  -c 'select current_database(),t2.schemaname,t2.relname,t2.indexrelname,t2.idx_scan,t2.idx_tup_read,t2.idx_tup_fetch,pg_size_pretty(pg_relation_size(indexrelid))
	from pg_stat_all_tables t1,pg_stat_all_indexes t2
	where t1.relid=t2.relid and t2.idx_scan<10 and t2.schemaname not in ($$pg_toast$$,$$pg_catalog$$)
	and indexrelid not in
	(select conindid from pg_constraint where contype in ($$p$$,$$u$$,$$f$$)) and pg_relation_size(indexrelid)>65536
	order by pg_relation_size(indexrelid) desc;'`

	idx_scan_origin_list=$(getSQLResult "$idx_scan_detail")
	idx_scan_list=`echo "$idx_scan_origin_list" | sed s/[[:space:]]//g | grep -Ev "^$" | awk -F"|" '{print $5}'`

	if [[ $idx_scan_list'x' == 'x' ]];then
		wResult "NORMAL" db_unused_idx_check
		wDetail "数据库中不存在使用次数不超过10次的索引\n$idx_scan_detail" db_unused_idx_check
	else
		wResult "WARNING" db_unused_idx_check
		wDetail "$idx_scan_detail" db_unused_idx_check
	fi
}

get_db_invalid_idx_check() {
	echo -e "#################  失效索引检查  #################"
	wResult "NORMAL" db_invalid_idx_check
	invalid_idx_sql="with temp as(
				select cla2.relname tablename,cla.relname idxname,idx.indisusable,idx.indisvalid from pg_index idx
				left join pg_class cla on cla.oid=idx.indexrelid
				left join pg_class cla2 on cla2.oid=idx.indrelid
				where idx.indisusable is false or idx.indisvalid is false
			)select current_database(),tbl.schemaname,tbl.tablename,temp.idxname,temp.indisusable,temp.indisvalid from temp,pg_tables tbl where temp.tablename=tbl.tablename;"
	for db_name in ${db_list[@]}
	do
		invalid_idx_detail=`vsql -W $PGPASSWORD $db_name -c "$invalid_idx_sql"`
		invalid_idx_list=$(getSQLResult "$invalid_idx_detail")
		if [[ $invalid_idx_list'x' != 'x' ]];then
			wResult "ERROR" db_invalid_idx_check
			wDetail "数据库${db_name}中存在失效索引:\n$invalid_idx_detail\n" db_invalid_idx_check
		else
			wDetail "数据库${db_name}中无失效索引\n" db_invalid_idx_check
		fi
	done
}

#LICENSE检查
license_path=''
license_info=''
get_db_license_check(){
	echo -e "#################  数据库LICENSE检查  #################"
	license_path=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select setting from pg_settings where name ='license_path'" | sed s/[[:space:]]//g`
	if [[ -e "$license_path" ]];then
		license_info=`vb_licensetool --dump=$license_path`
		if [[ $license_info'x' != 'x' ]];then
			expire_time=`echo "$license_info"|grep -i Expires|awk -F'Expires On' '{print $2}'|awk -F"'" '{print $2}'`
			expire_gap=$(($(date -d "$expire_time" +%s )-$(date +%s)))

			if [ $expire_gap -ge 7776000 ];then
				wResult "NORMAL" db_license_check
			elif [ $expire_gap -lt 7776000 ];then
				wResult "WARNING" db_license_check
				wDetail "数据库license将在90天内到期！！！\n" db_license_check
			fi

			wDetail "license文件的信息为:\n$license_info" db_license_check
		else
			wResult "UNKOWN" db_license_check
			wDetail "执行结果报错，如果数据库版本低于2.2.10，没有vb_licensetool命令" db_license_check
		fi
	else
		wResult "UNKOWN" db_license_check
		wDetail "没有获取到数据库license文件的路径。检查路径意外事件，数据库普通用户可能也无法获取license_path参数" db_license_check
	fi
}


################################# 高风险项检查 ##########################

declare -a risk_arr
declare -A risk_dict risk_suggestion

declare -A risk_functions_2210=(
	["get_2210_function_down_check"]=12
	["get_before_row_update"]=12
	["get_virtual_column"]=12
	["get_2210_switchover_down_check"]=13
	["get_drop_column"]=13
	["insert_and_merge_check"]=13
	["get_2210_query_exception_check"]=15
	["get_2210_grammer_down_check"]=17
	["get_curdate_time_exception_check"]=17
	["get_multiple_assignments_check"]=18
	["get_default_value_confusion_check"]=18
	["get_psu17_stat_priv_check"]=18
	["get_2210_log_dead_loop_check"]=19
	["get_nested_view_modify_field_check"]=19
	["get_hash_index_redo_check"]=19
	["get_remotecopy_check"]=19
	["get_clustername_tbs_check"]=19
	["get_insert_vacuum_check"]=19
	["get_bind_variable_check"]=19
	# 暂无解决版本
	["get_track_activity_size"]=25
)
declare -A risk_functions_2215=(
	["get_drop_column"]=1
	["insert_and_merge_check"]=1
	["get_2215_down_one_check"]=2
	["get_2215_down_two_check"]=3
	["get_data_pass_work_mem_down_check"]=3
	["get_curdate_time_exception_check"]=4
	["get_failover_build_check"]=4
	["get_multiple_assignments_check"]=5
	["get_2215_down_three_check"]=5
	["get_default_value_confusion_check"]=5
	["get_nested_view_modify_field_check"]=5
	["get_2215_anonymous_block_down_check"]=6
	["get_2215_job_dblink_down_check"]=6
	["get_2215_nested_call_procedure_down_check"]=6
	["get_parallel_update_down_check"]=6
	["get_query_dump_check"]=6
	["get_2215_union_in_check"]=6
	["get_2215_ofdw_down_check"]=7
	["get_2215_function_down_check"]=7
	["get_2215_job_null_id_check"]=7
	["get_parallel_restore_check"]=7
	["get_query_error_check"]=8
	["get_2215_long_plan_down_check"]=8
	["get_2215_rebuild_function_down_check"]=8
	["get_hash_index_redo_check"]=8
	["get_2215_json_object_down_check"]=8
	["get_2215_memory_leak_check"]=8
	["get_2215_dump_grammar_error_check"]=8
	["get_2215_bmode_uservar_indexscan_check"]=8
	["get_2215_partition_key_diff_check"]=8
	["get_low_dymem_reload_check"]=8
	["get_insert_vacuum_check"]=8
	["get_auto_increment_dump_check"]=8
	["get_publication_drop_and_add_partition_check"]=8
	["get_2215_create_table_like_check"]=8
	["get_distinct_crash_check"]=8
	["get_audit_dump_fail_check"]=8
	["get_pbe_view_query_check"]=8
	["get_track_activity_size"]=9
	["get_procedure_query_dop_check"]=9
	["get_bind_variable_check"]=9
	["get_2215_demote_reload_down_check"]=9
	# 未修复
	["get_2215_number_no_index_check"]=25
)

declare -A risk_functions_308=(
	["get_auto_increment_dump_check"]=1
	["get_publication_drop_and_add_partition_check"]=1
	["get_distinct_crash_check"]=1
	["get_bind_variable_check"]=1
	["get_audit_dump_fail_check"]=1
)

#225
get_xlog_stacking_check(){
	risk_arr+=("xlog_stacking")
	risk_dict['xlog_stacking']="xlog堆积风险"

	if [[ "${is_streams}" == "true" ]];then
		is_standby=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "select pg_is_in_recovery()" ` # f t
		if [[ "${is_standby}" == "t" ]];then
			archove_mode=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "show archive_mode" ` # on off
			if [[ "${archove_mode}" == "on" ]];then
				wResult "WARNING" xlog_stacking
				wDetail "风险项详情:\n  pg_is_in_recovery=${is_standby}\narchive_mode=${archove_mode}\n当前节点为备库，并且开启归档，可能导致主库xlog堆积" xlog_stacking
				risk_suggestion['xlog_stacking']="在当前版本下，若是主备或集群环境，备库开启归档可能导致主库xlog堆积，建议关闭归档"
			else
				wResult "NORMAL" xlog_stacking
				wDetail "风险项详情:\n  pg_is_in_recovery=${is_standby}\narchive_mode=${archove_mode}\n当前节点为备库，归档已关闭" xlog_stacking
				risk_suggestion['xlog_stacking']="在当前版本下，若是主备或集群环境，备库开启归档可能导致主库xlog堆积"
			fi
		else
			wResult "NORMAL" xlog_stacking
			wDetail "风险项详情:\n  pg_is_in_recovery=${is_standby}\narchive_mode=${archove_mode}\n当前节点为主库" xlog_stacking
			risk_suggestion['xlog_stacking']="在当前版本下，若是主备或集群环境，备库开启归档可能导致主库xlog堆积"
		fi
	else
		wResult "NORMAL" xlog_stacking
		wDetail "风险项详情:\n  pg_is_in_recovery=${is_standby}\narchive_mode=${archove_mode}\n当前节点为单节点" xlog_stacking
		risk_suggestion['xlog_stacking']="在当前版本下，若是主备或集群环境，备库开启归档可能导致主库xlog堆积"
	fi
}

get_225_data_loss_check(){
	risk_arr+=("225_data_loss")
	risk_dict['225_data_loss']="数据丢失风险"
	enable_incremental_checkpoint=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "show enable_incremental_checkpoint" ` #on off

	if [[ "${enable_incremental_checkpoint}" == "on" ]];then
		wResult "WARNING" 225_data_loss
		wDetail "风险项详情:\n  enable_incremental_checkpoint=${enable_incremental_checkpoint}\n增量检查点已开启" 225_data_loss
		risk_suggestion['225_data_loss']="当前版本下，如果enable_incremental_checkpoint=off状态下异常重启时有丢数据的风险"
	else
		wResult "NORMAL" 225_data_loss
		wDetail "风险项详情:\n  enable_incremental_checkpoint=${enable_incremental_checkpoint}\n增量检查点已关闭，存在异常重启时丢失数据的风险" 225_data_loss
		risk_suggestion['225_data_loss']="当前版本下，如果enable_incremental_checkpoint=off状态下异常重启时有丢数据的风险"
	fi
}

get_225_dump_error_check() {
	risk_arr+=("225_dump_error")
	risk_dict['225_dump_error']="vb_dump分区表主键错误风险"
	risk_suggestion['225_dump_error']="手动修改导出的sql脚本，将ALTER TABLE ? ADD CONSTRAINT ? PRIMARY KEY (?, tableoid);中的tableoid去掉；<br>建议升级至v2.2 build 10 或者 v2.2 build 15版本"
	wResult "WARNING" 225_dump_error
	wDetail "风险项详情:\n  vb_dump导出带主键的分区表，会在生成的主键DDL会自动添加tableoid列导致导入恢复时报错：included columns must not intersect with key columns" 225_dump_error
}

get_225_standby_slow_check() {
	wal_level=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show wal_level"`
	if [[ "$wal_level" == "hot_standby" ]]; then
		risk_arr+=("225_standby_slow")
		risk_dict['225_standby_slow']="备库慢查询风险"
		risk_suggestion['225_standby_slow']="从v2.2 build 15 PSU 11开始，开启并行回放就可规避；v2.2 build 15及v3.0.8无此问题"
		wResult "WARNING" 225_standby_slow
		wDetail "风险项详情:\n  开启hot_standby + btree vacuum，会导致备库回放日志慢" 225_standby_slow
	fi
}

#2210
get_2210_function_down_check(){
	risk_arr+=("2210_down_one")
	risk_dict['2210_down_one']="特定函数宕库风险"
	risk_suggestion['2210_down_one']="避免在Oracle(A)兼容性下使用regexp_count函数，建议升级至v2.2 build 10 PSU12及以上版本"
	wResult "WARNING" 2210_down_one
	wDetail "风险项详情:\n  regexp_count()实现oracle的特性，在返回所有匹配模式时，保存信息的内存大小判断逻辑有误，导致没有预分配足够大的内存，出现写越界" 2210_down_one
}

get_2210_switchover_down_check(){
	risk_arr+=("2210_switchover_down")
	risk_dict['2210_switchover_down']="切换导致原主库宕库风险"
	risk_suggestion['2210_switchover_down']="主备架构下避免在备库执行vb_ctl switchover，建议升级至v2.2 build 10 PSU13及以上版本以规避该风险"
	wResult "WARNING" 2210_switchover_down
	wDetail "风险项详情:\n  在当前版本下，在备库执行vb_ctl switchover存在原主库崩溃的风险" 2210_switchover_down
}

get_2210_grammer_down_check(){
	risk_arr+=("2210_grammer_down")
	risk_dict['2210_grammer_down']="特定语法宕库风险"
	risk_suggestion['2210_grammer_down']="避免使用(+)语法进行连接，可修改成left join、right join语法，建议升级至v2.2 build 10 PSU15及以上版本以规避该风险"
	wResult "WARNING" 2210_grammer_down
	wDetail "风险项详情:\n  在当前版本下的MySQL(B)兼容性库中，在大小写不敏感的情况下，若是两表连接查询使用(+)连接语法存在宕库风险" 2210_grammer_down
}

get_remotecopy_check() {
	if [[ "$commit_version" == "11033" ]]; then
		risk_arr+=("remotecopy_check")
		risk_dict['remotecopy_check']="vb_remotecopy会话无法释放风险"
		risk_suggestion['remotecopy_check']="重启实例以释放会话；<br>建议升级至v2.2 build 10 PSU19及以上版本，以规避该风险"
		wResult "WARNING" remotecopy_check
		wDetail "风险项详情:\n  PSU5版本使用vb_remotecopy插件执行copy，调用pg_terminate_backend()无法释放对应会话" remotecopy_check
	fi
}

drop_column_temp=false
get_drop_column(){

	risk_arr+=("drop_column")
	risk_dict['drop_column']="删除字段检查"

	if [[ "${build_version}" -gt "10" ]]; then
		risk_suggestion['drop_column']="尽量避免对做过删除列的表执行merge into语法或是insert all语法<br>建议升级版本至v2.2 build 15 PSU2及以上版本，以规避该风险"
		wDetail "风险项详情:\n  在当前版本若是对删除列的表执行Merge into 语法或是 insert all语法会出现报错\n" drop_column
	else
		risk_suggestion['drop_column']="尽量避免对做过删除列的表执行merge into语法或是insert all语法<br>建议升级版本至v2.2 build 10 PSU13及以上版本，以规避该风险"
		wDetail "风险项详情:\n  在当前版本若是对删除列的表执行Merge into 语法或是 insert all语法可能会导致宕机，最严重的情况下会写坏数据，插入数据错误\n" drop_column
	fi

	declare -A db_drop_columns_info
	declare -A db_drop_columns_count

	for db_name in ${db_list[@]}
	do
		drop_columns=`vsql  -W $PGPASSWORD  $db_name -c "SELECT DISTINCT n.nspname AS schema_name, c.relname AS table_name
		FROM pg_class c
		JOIN pg_attribute a ON c.oid = a.attrelid
		JOIN pg_namespace n ON c.relnamespace = n.oid
		WHERE a.attisdropped = true;"`
		drop_columns_list=$(getSQLResult "$drop_columns")
		drop_columns_count=$(echo "$drop_columns_list" | grep -v '^$' | wc -l) # 计算行数，排除空行
		db_drop_columns_info[$db_name]="$drop_columns"
		db_drop_columns_count[$db_name]=$drop_columns_count
	done

	# 根据删除字段数量排序数据库名称
	sorted_db_names=($(for db_name in "${!db_drop_columns_count[@]}"; do echo "$db_name ${db_drop_columns_count[$db_name]}"; done | sort -rn -k2 | cut -d' ' -f1))

	# 按排序后的顺序调用 wDetail 函数
	for db_name in "${sorted_db_names[@]}"
	do
		drop_columns_list=${db_drop_columns_info[$db_name]}
		if [ ${db_drop_columns_count[$db_name]} -eq 0 ];then
			wDetail "数据库 $db_name 暂无删除字段操作\n" drop_column
		else
			drop_column_temp=true
			wDetail "数据库 $db_name 中有${db_drop_columns_count[$db_name]}个表存在删除字段操作!!!\n$drop_columns_list\n" drop_column
		fi
	done

	if "$drop_column_temp"; then
		wResult "WARNING" drop_column
	else
		wResult "NORMAL" drop_column
	fi
}

virtual_column_temp=false
# build_version=''
get_virtual_column(){
	# echo -e "#################  虚拟列检查  #################"
	risk_arr+=("virtual_column")
	risk_dict['virtual_column']="虚拟列检查"

	wDetail "风险项详情:\n  在当前版本中，存在虚拟列并且被并发更新的场景下存在宕机风险\n" virtual_column
	risk_suggestion['virtual_column']="建议升级版本至v2.2 build 10 PSU12及以上版本，以规避该风险"

	# if [[ "${commit_version}" -ge "15917" ]];then
	# 	wResult "NORMAL" virtual_column
	# 	wDetail "当前版本V2.2 Build${build_version} commit${commit_version} 无该问题，不进行检查" virtual_column
	# 	return 0
	# fi

	for db_name in ${db_list[@]}
	do
		virtual_columns=`vsql  -W $PGPASSWORD -d $db_name -c "select
		a.attname,
		relname, (
			SELECT
			h.adgencol
			FROM
			pg_catalog.pg_attrdef h
			WHERE
			h.adrelid = a.attrelid
			AND h.adnum = a.attnum
		) AS generated_column
		from
		pg_attribute a
		join pg_class on oid = attrelid
		where
		generated_column = 's';"`
		virtual_columns_list=$(getSQLResult "$virtual_columns")
		if [[ $virtual_columns_list'x' == 'x' ]];then
			wDetail "数据库 $db_name 暂无虚拟列\n$virtual_columns\n" virtual_column
		else
			virtual_column_temp=true
			wDetail "数据库 $db_name 存在虚拟列!!!\n$virtual_columns\n" virtual_column
		fi
	done

	if "$virtual_column_temp"; then
		wResult "FATAL" virtual_column
	else
		wResult "NORMAL" virtual_column
	fi
}


before_row_update_temp=false
get_before_row_update(){
	# echo -e "#################  触发器检查  #################"
	risk_arr+=("before_row_update")
	risk_dict['before_row_update']="触发器检查"

	risk_suggestion['before_row_update']="建议升级版本至v2.2 build 10 PSU12及以上版本，以规避该风险"
	wDetail "风险项详情:\n  若是存在Before Row Update触发器，在当前版本部分并发更新场景下存在数据不一致或宕机风险\n" before_row_update

	for db_name in ${db_list[@]}
	do
		before_row_updates=`vsql  -W $PGPASSWORD  $db_name  -c "select * from pg_catalog.all_triggers where
		trigger_type = 'BEFORE ROW'
		and triggering_event = 'UPDATE';"`
		before_row_updates_list=$(getSQLResult "$before_row_updates")

		if [[ $before_row_updates_list'x' == 'x' ]];then

			wDetail "数据库 $db_name 暂无before row update触发器\n$before_row_updates\n" before_row_update
		else
			before_row_update_temp=true
			wDetail "数据库 $db_name 存在before row update触发器\n$before_row_updates\n" before_row_update
		fi

	done

	if "$before_row_update_temp"; then
		wResult "WARNING" before_row_update
	else
		wResult "NORMAL" before_row_update
	fi
}

# insert all 与 merge into 检查
check_in_pg_stat_statements=''
check_in_gs_asp=''
check_in_dbe_perf=''
check_enable_opfusion=''
pss_flag=false
ga_flag=false
dp_flag=false
eo_flag=false
insert_and_merge_check(){
	# echo -e "#################  版本漏洞检查  #################"
	risk_arr+=("insert_and_merge")
	risk_dict['insert_and_merge']="版本漏洞检查"

	if [[ "${build_version}" -gt "10" ]]; then
		risk_suggestion['insert_and_merge']="建议升级版本至v2.2 build 15 PSU2及以上版本，以规避该风险"
	else
		risk_suggestion['insert_and_merge']="建议升级版本至v2.2 build 10 PSU13及以上版本，以规避该风险"
	fi

	wResult "NORMAL" insert_and_merge

	if [[ "${commit_version}" -ge "17428" ]];then
		wDetail "当前版本V2.2 Build${build_version} commit${commit_version} 无该问题，不进行检查" insert_and_merge
		return 0
	fi

	# enable_opfusion检查
	check_enable_opfusion=$(psql -W $PGPASSWORD --pset=pager=off -q -t -A -c  "show enable_opfusion")
	if [ "$check_enable_opfusion" == "off" ]; then
		wDetail "enable_opfusion已关闭:\n$check_enable_opfusion" insert_and_merge
	else
		wDetail "enable_opfusion未关闭!!!:\n$check_enable_opfusion" insert_and_merge
		wResult "FATAL" insert_and_merge
	fi

	# dbe_perf.statement检查
	if [[ $exe_user == "$DB_USER" ]];then
		reset_pguser=$PGUSER
		reset_pgpassword=$PGPASSWORD
		reset_pghost=$PGHOST
		unset -v PGUSER
		unset -v PGPASSWORD
		unset -v PGHOST
		check_in_dbe_perf=`vsql -c "SELECT *
		FROM dbe_perf.statement
		WHERE (query ilike '%merge into%' OR query ilike '%insert all%')
		AND query NOT ILIKE '%select * from pg_stat_statements'
		AND query NOT ILIKE '%select * from gs_asp%';"`
		##重新设置为vbadmin
		export PGUSER=$reset_pguser
		export PGPASSWORD=$reset_pgpassword
		export PGHOST=$reset_pghost
	else
		check_in_dbe_perf=$(su - $DB_USER -c "source ~/.bashrc;vsql -W $PGPASSWORD -d postgres -c \"SELECT *
		FROM dbe_perf.statement
		WHERE (query ilike '%merge into%' OR query ilike '%insert all%')
		AND query NOT ILIKE '%select * from pg_stat_statements'
		AND query NOT ILIKE '%select * from gs_asp%';\"")
	fi
	check_in_dbe_perf_result=$(getSQLResult "$check_in_dbe_perf")
	if [[ $check_in_dbe_perf_result'x' == 'x' ]]; then
		wDetail "dbe_perf.statement中暂无insert all 或 merge into 相关语句\n$check_in_dbe_perf\n" insert_and_merge
	else
		wDetail "dbe_perf.statement中存在insert all 或 merge into 相关语句!!!\n$check_in_dbe_perf\n" insert_and_merge
		wResult "FATAL" insert_and_merge
	fi
	# pg_stat_statements检查
	db_extension_detail=`vsql -W $PGPASSWORD -d postgres -c "select current_database(),extname from pg_extension where extname ='pg_stat_statements'"`
	db_extension_list=$(getSQLResult "$db_extension_detail")
	if [[ $db_extension_list'x' != 'x' ]];then

		spl_value=`vsql -W $PGPASSWORD -t -c "show shared_preload_libraries" | sed -n 's/.*\(pg_stat_statements\).*/\1/p'`

		if [[ $spl_value == 'pg_stat_statements' ]]; then

			check_in_pg_stat_statements=`vsql  -W $PGPASSWORD -d postgres -c "SELECT *
			FROM pg_stat_statements
			WHERE (query ilike '%merge into%' OR query ilike '%insert all%')
			AND query NOT ILIKE '%select * from dbe_perf.statement%'
			AND query NOT ILIKE '%select * from gs_asp%';"`
			check_in_pg_stat_statements_result=$(getSQLResult "$check_in_pg_stat_statements")

			if [[ $check_in_pg_stat_statements_result'x' == 'x' ]]; then
				wDetail "pg_stat_statements中暂无insert all 或 merge into 相关语句\n$check_in_pg_stat_statements\n" insert_and_merge
			else
				wDetail "pg_stat_statements中存在insert all 或 merge into 相关语句!!!\n$check_in_pg_stat_statements\n" insert_and_merge
				wResult "FATAL" insert_and_merge
			fi
		else
			wDetail "shared_preload_libraries中未配置pg_stat_statements!!!\n $db_extension_detail\n" insert_and_merge
		fi

	else
		wDetail "postgres数据库没有安装 pg_stat_statements!!!\n $db_extension_detail\n" insert_and_merge
	fi

	#  gs_asp检查
	gs_asp_temp=$(psql -W $PGPASSWORD -d postgres --pset=pager=off -q -t -A -c  "select 'exists' from pg_tables where tablename = 'gs_asp'")

	if [ "$gs_asp_temp" == "exists" ]; then
		check_in_gs_asp=`vsql -W $PGPASSWORD -d postgres -c "SELECT *
		FROM gs_asp
		WHERE (unique_query ilike '%merge into%' OR unique_query ilike '%insert all%')
		AND unique_query NOT ILIKE '%select * from dbe_perf.statement%'
		AND unique_query NOT ILIKE '%select * from gs_asp%';"`
		check_in_gs_asp_result=$(getSQLResult "$check_in_gs_asp")
		if [[ $check_in_gs_asp_result'x' == 'x' ]]; then
			wDetail "gs_asp中暂无insert all 或 merge into 相关语句\n$check_in_gs_asp\n" insert_and_merge
		else
			wDetail "gs_asp中存在insert all 或 merge into 相关语句!!!\n$check_in_gs_asp\n" insert_and_merge
			wResult "FATAL" insert_and_merge
		fi
	else
		wDetail "无gs_asp表\n" insert_and_merge
	fi

}

get_2210_query_exception_check(){
	risk_arr+=("2210_query_exception")
	risk_dict['2210_query_exception']="查询异常风险"
	risk_suggestion['2210_query_exception']="建议升级数据库版本至v2.2 Build 15以规避该风险"
	wResult "WARNING" 2210_query_exception
	wDetail "风险项详情:\n  在当前版本中，若是在pbe场景下，多个unset与string_to_array一起使用，可能会导致个别数据错位或是无法查询" 2210_query_exception
}

get_2210_log_dead_loop_check(){
	risk_arr+=("2210_log_dead_loop")
	risk_dict['2210_log_dead_loop']="日志死循环风险"
	wResult "WARNING" 2210_log_dead_loop
	if [[ "${patch_version}" -ge "17" ]]; then 
		wDetail "风险项详情:\n  在当前版本中，若是application_name为空，并且在同一事务执行出错查询或是连接中断，select报错，存在日志死循环写入的风险。\n最终会导致CPU占用高与日志异常增长。" 2210_log_dead_loop
		risk_suggestion['2210_log_dead_loop']="可通过设置application_name='XXX'(不为空)或是使用2.10以上的jdbc驱动临时规避<br>建议升级数据库版本至v2.2 Build 10 PSU 19及以上版本规避该风险"
	else
		wDetail "风险项详情:\n  在当前版本中，java客户端在关闭连接的时候处于事务abort状态并且连接的会话EventTriggerCache状态不为Valid，存在日志死循环写入的风险。\n最终会导致CPU占用高与日志异常增长。" 2210_log_dead_loop
		risk_suggestion['2210_log_dead_loop']="可通过数据库层清理掉对应的线程应急处理，建议升级数据库版本至v2.2 Build 10 PSU 19及以上版本规避该风险"
	fi

}

get_clustername_tbs_check () {
	if [[ "${is_cluster}" == "true" ]]; then
		pgxc_node_name=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "select setting from pg_settings where name = 'pgxc_node_name' and (setting like '%pg_tblspc' or setting = 'base');"`
		if [[ -n "${pgxc_node_name}" ]]; then
			risk_arr+=("clustername_tbs_check")
			risk_dict['clustername_tbs_check']="集群名称风险"
			wResult "WARNING" clustername_tbs_check
			wDetail "风险项详情:\n  当前pgxc_node_name为${pgxc_node_name}。<br>集群pgxc_node_name参数配置base或pg_tblspc结尾的名字，且使用自定义表空间时，可能会导致增量build失败。" clustername_tbs_check
			risk_suggestion['clustername_tbs_check']="新装的集群pgxc_node_name参数不配置base或 pg_tblspc结尾的名字<br>已有数据而pgxc_node_name配置base或 pg_tblspc结尾的名字的集群，想办法先不要自定义tablespace，或把库迁回pg_default，暂时没有更好的方案，因为pgxc_node_name这个参数不能改。"
		fi
	fi
}

get_psu17_stat_priv_check() {
	if [[ "${build_version}" -eq "17" ]]; then
		risk_arr+=("psu17_stat_priv_check")
		risk_dict['psu17_stat_priv_check']="统计视图宕库风险"
		wResult "WARNING" psu17_stat_priv_check
		wDetail "风险项详情:\n  在PSU 17版本中，普通用户查询pg_stat_activity视图会导致实例Crash" psu17_stat_priv_check
		risk_suggestion['psu17_stat_priv_check']="授予普通用户monadmin以规避问题；<br>建议升级数据库版本至v2.2 Build 10 PSU 18及以上版本规避该风险"
	fi
}

# 2210通用
get_2210_jdbc_unable_query_check(){
	risk_arr+=("2210_jdbc_unable_query")
	enable_opfusion=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "show enable_opfusion")
	risk_dict['2210_jdbc_unable_query']="JDBC无法查询风险"
	if [[ "${enable_opfusion}" == "on" ]]; then
		risk_suggestion['2210_jdbc_unable_query']="将enable_opfusion设置为off可规避该风险，建议升级数据库版本至v2.2 Build 15"
		wResult "WARNING" 2210_jdbc_unable_query
		wDetail "风险项详情:\n  当前参数设置enable_opfusion=${enable_opfusion}<br>当前版本开启enable_opfusion参数，应用在连接数据库执行查询操作时，存在无法获取结果的风险。" 2210_jdbc_unable_query
	else
		risk_suggestion['2210_jdbc_unable_query']="建议升级数据库版本至v2.2 Build 15以规避该风险"
		wResult "NORMAL" 2210_jdbc_unable_query
		wDetail "风险项详情:\n  当前参数设置enable_opfusion=${enable_opfusion}<br>当前版本开启enable_opfusion参数，应用在连接数据库执行查询操作时，存在无法获取结果的风险" 2210_jdbc_unable_query
	fi
}

get_2210_data_exception_check(){
	risk_arr+=("2210_data_exception")
	risk_dict['2210_data_exception']="数据异常风险"
	risk_suggestion['2210_data_exception']="建议升级数据库版本至v2.2 Build 15以规避该风险"
	wResult "WARNING" 2210_data_exception
	wDetail "风险项详情:\n  在当前版本中，若是出现修改表空间后执行DML,并且在shared_buffers存在残留时，将表空间修改回原有表空间，再次执行查询结果为未修改前的数据，并且同时备库会出现反复重启的现象" 2210_data_exception
}

get_2210_view_failure_check(){
	risk_arr+=("2210_view_failure")
	risk_dict['2210_view_failure']="视图失效风险"
	risk_suggestion['2210_view_failure']="建议升级数据库版本至v2.2 Build 15以规避该风险"
	wResult "WARNING" 2210_view_failure
	wDetail "风险项详情:\n  在当前版本中，若是重建package，依赖package中的function的视图存在失效的风险" 2210_view_failure
}

get_2210_standby_slow_check() {
	wal_level=`vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show wal_level"`
	if [[ "$wal_level" == "hot_standby" ]]; then
		risk_arr+=("225_standby_slow")
		risk_dict['225_standby_slow']="备库慢查询风险"
		risk_suggestion['225_standby_slow']="PSU 11及以上版本开启并行回放可规避此问题；v2.2 build 15及v3.0.8无此问题"
		wResult "WARNING" 225_standby_slow
		wDetail "风险项详情:\n  开启hot_standby + btree vacuum，会导致备库回放日志慢" 225_standby_slow
	fi
}

# 2210/2215
get_curdate_time_exception_check(){
	risk_arr+=("curdate_time_exception")
	risk_dict['curdate_time_exception']="curdate函数结果异常"
	wResult "WARNING" curdate_time_exception
	if [[ "${build_version}" == "15" ]]; then
		wDetail "风险项详情:\n  在当前版本中的MySQL(B)兼容库下使用curdate函数时间会与服务器时间相差8个小时，可能会导致业务报错\n当前兼容性为db_compatibility=${db_compatibility}" curdate_time_exception
		risk_suggestion['curdate_time_exception']="规避curdate函数，可使用其他函数替代。建议升级数据库版本至v2.2 Build 15 PSU 4 以规避该风险"
	else
		wDetail "风险项详情:\n  在当前版本中的MySQL(B)兼容库下使用curdate函数时间会与服务器时间相差8个小时，可能会导致业务报错" curdate_time_exception
		risk_suggestion['curdate_time_exception']="规避curdate函数，可使用其他函数替代。建议升级数据库版本至v2.2 Build 10 PSU 17 以规避该风险"
	fi
}

get_bind_variable_check(){
	risk_arr+=("bind_variable")
	risk_dict['bind_variable']="绑定变量函数错误风险"
	if [[ "${big_actual_version}" < "3" ]]; then
		if [[ "${build_version}" -ge "15" ]]; then
			risk_suggestion['bind_variable']="建议升级数据库版本至v2.2 Build 15 PSU 9及以上版本规避该风险"
		else
			risk_suggestion['bind_variable']="建议升级数据库版本至v2.2 Build 10 PSU 19及以上版本规避该风险"
		fi
	else
		risk_suggestion['bind_variable']="建议升级数据库版本至v3.0 Build 8 PSU 1及以上版本规避该风险"
	fi
	wResult "WARNING" bind_variable
	wDetail "风险项详情:\n  在当前版本中，若是dbms_sql.parse接口在dbms_sql.close_cursor之前多次执行时，没有进行资源清理，会导致dbms_sql.parse执行异常，从而导致dbms_sql.bind_variable执行错误" bind_variable
}


get_default_value_confusion_check(){
	risk_arr+=("default_value_confusion")
	risk_dict['default_value_confusion']="默认值混乱风险"
	wResult "WARNING" default_value_confusion
	wDetail "风险项详情:\n  对表新增字段后插入数据，再修改新增字段的默认值会导致默认值混乱" default_value_confusion
	if [[ "${build_version}" == "15" ]]; then
		risk_suggestion['default_value_confusion']="避免此类修改。建议升级数据库版本至v2.2 Build 15 PSU 5 及以上版本规避该风险"
	else
		risk_suggestion['default_value_confusion']="避免此类修改。建议升级数据库版本至v2.2 Build 10 PSU 18 及以上版本规避该风险"
	fi
}

partition_table_count=0
get_insert_vacuum_check() {
	partition_table_count=$(vsql -W $PGPASSWORD --pset=pager=off -d $PGDATABASE -q -A -t -c "select count(*) from pg_class where parttype in ('a', 'b', 'p', 'v', 's') and relkind='r';")
	if [[ "${partition_table_count}" -gt 0 ]]; then
		if [[ "${db_compatibility}" == "PG" ]]; then
			risk_arr+=("insert_vacuum")
			risk_dict['insert_vacuum']="分区表插入Vacuum并行宕库风险"
			risk_suggestion['insert_vacuum']="PG分区表改成Oracle兼容类的分区表；<br>建议升级至v2.2 build 10 PSU 19或v2.2 build 15 PSU 8及以上版本规避该风险"
			wResult "WARNING" insert_vacuum
			wDetail "风险项详情:\n  一个会话一直执行insert PG分区表的语句，一个会话一直执行vacuum freeze，会触发数据库实例crash" insert_vacuum
		fi
	fi
}

get_parallel_restore_check() {
	risk_arr+=("parallel_restore")
	risk_dict['parallel_restore']="vb_restore阻塞风险"
	# 文档里的workaround我打不开，显示没有权限
	risk_suggestion['parallel_restore']="建议升级至v2.2 build 15 PSU7及以上版本规避该风险"
	wResult "WARNING" parallel_restore
	wDetail "风险项详情:\n  表的parallel_worker参数>1时，执行vb_restore -j n>1会阻塞数据库连接" parallel_restore
}

#2215
get_2215_down_one_check(){
	risk_arr+=("2215_down_one")
	risk_dict['2215_down_one']="特定条件查询宕库风险"
	risk_suggestion['2215_down_one']="将vastbase_sql_mode添加only full group by参数可规避，建议升级至v2.2 build 15 PSU2及以上版本"
	wResult "WARNING" 2215_down_one
	wDetail "风险项详情:\n  在MySQL(B)兼容性下，设置参数vastbase_sql_mode = ''，执行查询涉及到max和min函数的表上有索引会导致数据库宕机" 2215_down_one
}



get_2215_down_two_check(){
	risk_arr+=("2215_down_two")
	risk_dict['2215_down_two']="特定语法增改列宕库风险"
	risk_suggestion['2215_down_two']="执行DDL语句后手动analyze表可规避，建议升级至v2.2 build 15 PSU3及以上版本"
	wResult "WARNING" 2215_down_two
	wDetail "风险项详情:\n  alter table ... add/modify/change ... first/after ...; \n指定位置增加/更新列时会出现pg_attribute中的列序号重新排列，但代码中未更新pg_statistic统计信息\n导致列序号及对应的统计信息不一致，查询统计信息deform时出现宕机" 2215_down_two
}


get_2215_number_no_index_check(){
	if [[ "${patch_version}" -ge 3 ]]; then
		if [[ "${db_compatibility}" == "A" ]]; then
			enable_oranumber_type=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "show enable_oranumber_type")
			risk_arr+=("2215_number_no_index")
			risk_dict['2215_number_no_index']="number类型无法走索引风险"
			risk_suggestion['2215_number_no_index']="enable_oranumber_type设置为off可规避，建议升级至v2.2 build 15 PSU3及以上版本"
			wResult "WARNING" 2215_number_no_index
			wDetail "风险项详情:\n  在当前版本中，若是enable_oranumber_type参数值为on(当前enable_oranumber_type=${enable_oranumber_type})，并且创建的表索引类型是number\njdbc查询时传参是numeric，会导致number类型无法走索引" 2215_number_no_index
		fi
	fi
}

get_data_pass_work_mem_down_check(){
	risk_arr+=("data_pass_work_mem_down")
	risk_dict['data_pass_work_mem_down']="表数据超work_mem风险"
	risk_suggestion['data_pass_work_mem_down']="避免此类写法，建议升级至v2.2 build 15 PSU5及以上版本"
	wResult "WARNING" data_pass_work_mem_down
	wDetail "风险项详情:\n  当前版本若是执行计划使用了HASH JOIN，并且表的数据大小超过work_men设置的内存大小，存在宕库风险" data_pass_work_mem_down
}

get_2215_down_three_check(){
	risk_arr+=("2215_down_three")
	risk_dict['2215_down_three']="特定语法导致宕库风险"
	risk_suggestion['2215_down_three']="避免此类写法，建议升级至v2.2 build 15 PSU5及以上版本"
	wResult "WARNING" 2215_down_three
	wDetail "风险项详情:\n  当前版本MSSQL兼容性数据库查询执行sql字符串用||而不是单引号会导致宕库" 2215_down_three
}

get_2215_anonymous_block_down_check(){
	risk_arr+=("2215_anonymous_block_down")
	risk_dict['2215_anonymous_block_down']="匿名块Table类型风险"
	risk_suggestion['2215_anonymous_block_down']="确保匿名块中的变量类型不为自定义的Table类型，建议升级至v2.2 build 15 PSU6及以上版本"
	wResult "WARNING" 2215_anonymous_block_down
	wDetail "风险项详情:\n  当前版本MSSQL兼容性数据库使用匿名块查询自定义类型，并且自定义类型为Table时，存在宕库风险" 2215_anonymous_block_down
}

get_2215_job_dblink_down_check(){
	risk_arr+=("2215_job_dblink_down")
	risk_dict['2215_job_dblink_down']="定时任务使用dblink风险"
	risk_suggestion['2215_job_dblink_down']="建议升级至v2.2 build 15 PSU6及以上版本规避该风险"
	wResult "WARNING" 2215_job_dblink_down
	wDetail "风险项详情:\n  当前版本定时任务使用的存储过程包含dblink时，执行该定时任务存在宕库风险" 2215_job_dblink_down
}

get_2215_nested_call_procedure_down_check(){
	risk_arr+=("2215_nested_call_procedure_down")
	risk_dict['2215_nested_call_procedure_down']="嵌套调用存储过程风险"
	risk_suggestion['2215_nested_call_procedure_down']="嵌套调用的存储过程避免同时含有exception与commit语法，建议升级至v2.2 build 15 PSU6及以上版本规避该风险"
	wResult "WARNING" 2215_nested_call_procedure_down
	wDetail "风险项详情:\n  若是存在存储过程A调用存储过程B，并且均含有exception与commit语法，则调用过程存在宕库风险" 2215_nested_call_procedure_down
}

# 2210全版本/2215.6
get_parallel_update_down_check(){
	enable_opfusion=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c  "show enable_opfusion")
	if [[ "${enable_opfusion}" == "on" ]]; then
		wResult "WARNING" parallel_update_down
		risk_arr+=("parallel_update_down")
		risk_dict['parallel_update_down']="并行更新宕库风险"
		risk_suggestion['parallel_update_down']="生产环境不建议开启enable_opfusion，建议升级至v2.2 build 15 PSU6及以上版本规避该风险"
		wDetail "风险项详情:\n  在enable_opfusion开启的情况下，并发执行update，更新值为null时存在宕库风险\n当前配置enable_opfusion=${enable_opfusion}" parallel_update_down
	fi
}

get_query_dump_check(){
	risk_arr+=("query_dump")
	risk_dict['query_dump']="特定条件查询宕库风险"
	risk_suggestion['query_dump']="关闭并行: max_parallel_workers_per_gather=0 可规避，建议升级至v2.2 build 15 PSU6及以上版本规避该风险"
	wResult "WARNING" query_dump
	wDetail "风险项详情:\n  在pbe场景下，执行计划走nestloop，外表与内表都为并行seqscan或并行bitmapscan，并且外表存在filter过滤时，存在宕库风险" query_dump
}

get_2215_ofdw_down_check(){
	risk_arr+=("2215_ofdw_down")
	risk_dict['2215_ofdw_down']="fdw外部表宕库风险"
	risk_suggestion['2215_ofdw_down']="确保外部表列数与实际表列数相同，建议升级至v2.2 build 15 PSU7及以上版本规避该风险"
	wResult "WARNING" 2215_ofdw_down
	wDetail "风险项详情:\n  通过oracle_fdw创建的外部表列数若是多于实际表列数，访问该外部表存在宕库风险" 2215_ofdw_down
}

get_2215_function_down_check(){
	if [[ "${db_compatibility}" == "B" ]]; then
		risk_arr+=("2215_function_down")
		risk_dict['2215_function_down']="特定函数宕库风险"
		risk_suggestion['2215_function_down']="避免此类写法，建议升级至v2.2 build 15 PSU7及以上版本规避该风险"
		wResult "WARNING" 2215_function_down
		wDetail "风险项详情:\n  在MySQL(B)兼容库中，此类写法会触发宕库:\nselect char(to_date('2022-10-10','yyyy-mm-dd'),'DAY');" 2215_function_down
	fi
}

get_2215_job_null_id_check(){
	risk_arr+=("2215_job_null_id")
	risk_dict['2215_job_null_id']="job空值ID宕库风险"
	risk_suggestion['2215_job_null_id']="若是存在id为空值避免使用show events查看定时任务信息，建议升级至v2.2 build 15 PSU7及以上版本规避该风险"
	wResult "WARNING" 2215_job_null_id
	wDetail "风险项详情:\n  创建定时任务时指定ID为null，执行show events命令存在宕库风险" 2215_job_null_id
}



# 2210全版本/2215.8
get_query_error_check(){
	risk_arr+=("query_error")
	risk_dict['query_error']="特定语法查询错误风险"
	risk_suggestion['query_error']="可在数值侧加单引号规避，建议升级至v2.2 build 15 PSU8及以上版本规避该风险"
	wResult "WARNING" query_error
	wDetail "风险项详情:\n  varchar字段存储超过bigint范围(-2^63~2^63-1或0~2^64-1)的数值时，进行varchar字段=数值(数值在bigint范围内)的查询会出现values out of range 错误" query_error
}

track_activity_query_size=0
instr_unique_sql_count=0
get_track_activity_size() {
	track_activity_query_size=`vsql -d postgres -W $PGPASSWORD -q -A -t -c "show track_activity_query_size"`
	instr_unique_sql_count=`vsql -d postgres -W $PGPASSWORD -q -A -t -c "show instr_unique_sql_count"`
	if [[ "$track_activity_query_size" -gt 4096 ]] || [[ "$instr_unique_sql_count" -gt 200000 ]]; then
		risk_arr+=("track_activity_size")
		risk_dict['track_activity_size']="访问statement内存消耗过高风险"
		risk_suggestion['track_activity_size']="使用函数reset_unique_sql('local', 'all', 0)临时将已占用的内存空间释放；<br>建议将track_activity_query_size设置为4096以内，instr_unique_sql_count设置为200000以内"
		wResult "WARNING" track_activity_size
		wDetail "风险项详情:\n  track_activity_query_size和instr_unique_sql_count参数配置较大，使得dbe_perf.statement保留较多数据，会导致单个查询该视图的会话占用内存过高，因视图会频繁查询pg_settings表" track_activity_size
	fi

}

get_2215_long_plan_down_check(){
	risk_arr+=("2215_long_plan_down")
	risk_dict['2215_long_plan_down']="长SQL宕库风险"
	risk_suggestion['2215_long_plan_down']="建议升级至v2.2 build 15 PSU8及以上版本规避该风险"
	wResult "WARNING" 2215_long_plan_down
	wDetail "风险项详情:\n  高并发并且执行长SQL(执行计划大小超过1MB)的情况下，存在宕库风险" 2215_long_plan_down
}


rebuild_function_down_temp=false
get_2215_rebuild_function_down_check(){
	risk_arr+=("2215_rebuild_function_down")
	risk_dict["2215_rebuild_function_down"]="重建函数宕库风险"

	risk_suggestion['2215_rebuild_function_down']="逻辑复制只同步数据可规避，建议升级版本至v2.2 build 15 PSU8及以上版本"

	wDetail "风险项详情:\n  当前版本存在ddl_command_end、sql_drop、table_rewrite三种类型的触发器时，重建带视图依赖的函数有宕库风险\n" 2215_rebuild_function_down

	for db_name in ${db_list[@]}
	do
		rebuild_function_downs=`vsql  -W $PGPASSWORD  $db_name -c "SELECT evtname, evtevent FROM pg_event_trigger WHERE evtevent = 'ddl_command_end'
			UNION ALL
			SELECT evtname, evtevent FROM pg_event_trigger WHERE evtevent = 'sql_drop'
			UNION ALL
			SELECT evtname, evtevent FROM pg_event_trigger WHERE evtevent = 'table_rewrite';"`

		rebuild_function_downs_list=$(getSQLResult "$rebuild_function_downs")

		if [[ "$rebuild_function_downs_list" != "" ]];then
			rebuild_function_down_temp=true
			wDetail "数据库 $db_name 存在特定类型触发器\n$rebuild_function_downs\n" 2215_rebuild_function_down
		fi
	done
	if "$rebuild_function_down_temp"; then
		wResult "WARNING" 2215_rebuild_function_down
	else
		wResult "NORMAL" 2215_rebuild_function_down
	fi
}

get_nested_view_modify_field_check(){
	risk_arr+=("nested_view_modify_field")
	risk_dict['nested_view_modify_field']="嵌套视图基表修改风险"
	if [[ "${build_version}" == "10" ]]; then
		risk_suggestion['nested_view_modify_field']="建议升级至v2.2 build 10 PSU19及以上版本规避该风险"
	else
		risk_suggestion['nested_view_modify_field']="建议升级至v2.2 build 15 PSU5及以上版本规避该风险"
	fi
	wResult "WARNING" nested_view_modify_field
	wDetail "风险项详情:\n  嵌套视图中，若是修改子视图的基表字段类型，则会导致父视图查询报错" nested_view_modify_field
}

get_hash_index_redo_check(){
	risk_arr+=("hash_index_redo")
	risk_dict['hash_index_redo']="Hash索引redo风险"
	if [[ "${build_version}" == "10" ]]; then
		risk_suggestion['hash_index_redo']="v2.2 Build 10版本不建议使用Hash索引"
	else
		risk_suggestion['hash_index_redo']="建议升级至v2.2 build 15 PSU8及以上版本规避该风险"
	fi
	wResult "WARNING" hash_index_redo
	wDetail "风险项详情:\n  使用Hash索引时，备库执行redo会触发备库实例宕库" hash_index_redo
}

get_2215_json_object_down_check(){
	risk_arr+=("2215_json_object_down")
	risk_dict['2215_json_object_down']="json_object函数风险"
	risk_suggestion['2215_json_object_down']="若是使用json_object函数，确保内部不会传入text类型的null值，建议升级至v2.2 build 15 PSU8及以上版本规避该风险。"
	wResult "WARNING" 2215_json_object_down
	wDetail "风险项详情:\n  在MySQL(B)兼容性下，使用json_object函数传入text类型的null值存在宕库风险" 2215_json_object_down
}

get_2215_memory_leak_check(){
	risk_arr+=("2215_memory_leak")
	risk_dict['2215_memory_leak']="内存泄漏风险"
	risk_suggestion['2215_memory_leak']="建议升级至v2.2 build 15 PSU8及以上版本规避该风险。"
	wResult "WARNING" 2215_memory_leak
	wDetail "风险项详情:\n  若是使用cascade删除被多个包依赖的类型，在包内有注释的情况下存在内存泄漏风险" 2215_memory_leak
}

get_2215_dump_grammar_error_check(){
	risk_arr+=("2215_dump_grammar_error")
	risk_dict['2215_dump_grammar_error']="导出语法异常风险"
	risk_suggestion['2215_dump_grammar_error']="手动修改语法为ALTER PROCEDURE  name(argname argtype)  OWNER TO owner;<br>建议升级至v2.2 build 15 PSU8及以上版本规避该风险。"
	wResult "WARNING" 2215_dump_grammar_error
	wDetail "风险项详情:\n  使用vb_dump导出带默认值的存储过程后，会生成alter procedure 参数默认值的语法，导致导入时出现错误" 2215_dump_grammar_error
}

get_2215_bmode_uservar_indexscan_check(){
	if [[ "${db_compatibility}" == "B" ]]; then
		risk_arr+=("2215_bmode_uservar_indexscan")
		risk_dict['2215_bmode_uservar_indexscan']="执行包含用户变量语句风险"
		risk_suggestion['2215_bmode_uservar_indexscan']="关闭索引扫描 或者 业务开发SQL语句时，不使用用户自定义变量方式，改用数据库函数；<br>建议升级至v2.2 build 15 PSU8及以上版本规避该风险。"
		wResult "WARNING" 2215_bmode_uservar_indexscan
		wDetail "风险项详情:\n  MySQL(B)兼容性下，在执行包含用户自定义变量的SQL语句时，包含indexscan的执行计划会导致后续SQL运行停滞并且主机CPU资源耗尽的隐患" 2215_bmode_uservar_indexscan
	fi
}

get_2215_partition_key_diff_check(){
	if [[ "${partition_table_count}" -gt 0 ]]; then
		risk_arr+=("2215_partition_key_diff")
		risk_dict['2215_partition_key_diff']="分区表不一致风险"
		risk_suggestion['2215_partition_key_diff']="PSU3之前的版本在升级到PSU3后，需要对旧版本进行数据导出再导入"
		wResult "WARNING" 2215_partition_key_diff
		wDetail "风险项详情:\n  表达式分区键为0或null时，数据进入的分区在不同版本上会有所不同，当前已经从2.2.15PSU3之前的版本升级到2.2.15PSU3之后版本的用户，可能已经受到此问题的影响，需要特别关注数据的一致性和完整性。" 2215_partition_key_diff
	fi
}

get_2215_union_in_check(){
	risk_arr+=("2215_union_in")
	risk_dict['2215_union_in']="in对象过多查询报错风险"
	risk_suggestion['2215_union_in']="临时配置set qrw_inlist2join_optmode ='disable'以规避该问题；<br>建议升级至v2.2 build 15 PSU6及以上版本规避该风险"
	wResult "WARNING" 2215_union_in
	wDetail "风险项详情:\n  SQL语句中同时有UNION和IN筛选条件，且in中的取值个数大于10会报错ERROR: no relation entry for relid 2，在泛微OA中有类似SQL大概率会发生" 2215_union_in
}

get_2215_create_table_like_check(){
	if [[ "${db_compatibility}" == "B" ]]; then
		risk_arr+=("2215_create_table_like")
		risk_dict['2215_create_table_like']="LIKE语法建表宕库风险"
		risk_suggestion['2215_create_table_like']="可以使用CREATE TABLE XX AS SELECT 语法来替代；<br>建议升级至v2.2 build 15 PSU8及以上版本规避该风险"
		wResult "WARNING" 2215_create_table_like
		wDetail "风险项详情:\n  在B兼容性中，使用CREATE TABLE LIKE语法可能会导致数据库crash" 2215_create_table_like
	fi
}


get_2215_dump_disable_primary_key_check(){
	risk_arr+=("2215_dump_disable_primary_key")
	risk_dict['2215_dump_disable_primary_key']="失效主键导入异常风险"
	risk_suggestion['2215_dump_disable_primary_key']="确认库中是否有失效主键，在导出数据时尽量以文本形式，并且手动添加语句使其失效"
	wResult "WARNING" 2215_dump_disable_primary_key
	wDetail "风险项详情:\n  当前版本中，使用vb_dump导出已失效的主键约束时，导出的文件中主键未设置为失效，唯一约束生效可能会导致数据无法正常导入" 2215_dump_disable_primary_key
}

get_low_dymem_reload_check() {
	risk_arr+=("low_dymem_reload")
	risk_dict['low_dymem_reload']="低动态内存重载宕库风险"
	risk_suggestion['low_dymem_reload']="建议升级至v2.2 build 15 PSU8及以上版本规避该风险"
	wResult "WARNING" low_dymem_reload
	wDetail "风险项详情:\n  动态内存不足时，使用reload方法重载参数会导致进程退出" low_dymem_reload
}

get_failover_build_check() {
	if [[ "${patch_version}" -eq 3 ]]; then
		if [[ -n "${lowVersionInfo}" ]]; then
			risk_arr+=("failover_build")
			risk_dict['failover_build']="故障切换build风险"
			risk_suggestion['failover_build']="在has目录下创建\$PGDATA/pg_xlog文件夹的软链接；<br>建议升级至v2.2 build 15 PSU4及以上版本规避该风险"
			wResult "WARNING" failover_build
			wDetail "风险项详情:\n  2.2.15.3在数据库failover后只能全量build，会影响备库恢复的时间" failover_build
		fi
	fi
}


get_convert_crash_check(){
	if [[ "${db_compatibility}" == "MSSQL" ]]; then
		local track_stmt_stat_level=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show track_stmt_stat_level;"|awk -F ',' '{print$2}')
		if [[ "${track_stmt_stat_level}" != "L0" ]]; then
			risk_arr+=("convert_crash")
			risk_dict['convert_crash']="convert语句建表风险"
			risk_suggestion['convert_crash']="建议配置track_stmt_stat_level='off,L0'<br>升级至v2.2 build 15 PSU9及以上版本规避该风险"
			wResult "WARNING" convert_crash
			wDetail "风险项详情:\n  当前版本数据库在track_stmt_stat_level级别大于L1时，使用convert建表会导致宕库" convert_crash
		fi
	fi
}

get_procedure_query_dop_check(){
	risk_arr+=("procedure_query_dop")
	risk_dict['procedure_query_dop']="存储过程调整并发风险"
	risk_suggestion['procedure_query_dop']="建议存储过程中不使用query_dop,升级至v2.2 build 15 PSU9及以上版本规避该风险"
	wResult "WARNING" procedure_query_dop
	wDetail "风险项详情:\n  当前版本中，若是在存储过程内使用多个query_dop，仅有一个生效，其他的SQL出现执行无报错但是无结果的现象，从而导致存储过程结果不正确" procedure_query_dop
}

get_procedure_loop_query_dop_check(){
	risk_arr+=("procedure_loop_query_dop")
	risk_dict['procedure_loop_query_dop']="循环内使用并发风险"
	risk_suggestion['procedure_loop_query_dop']="建议避免在存储过程中的for循环中使用query_dop并行hint"
	wResult "WARNING" procedure_loop_query_dop
	wDetail "风险项详情:\n  当前版本中，若是在存储过程中的for循环中使用query_dop并行hint插入语句，运行后可能导致数据库宕机" procedure_loop_query_dop
}

get_multiple_assignments_check(){
	risk_arr+=("multiple_assignments")
	risk_dict['multiple_assignments']="多次赋值内存泄漏风险"
	if [[ "${build_version}" == "15" ]]; then
		risk_suggestion['multiple_assignments']="避免此类操作。建议升级数据库版本至v2.2 Build 15 PSU 5 及以上版本规避该风险"
	else
		risk_suggestion['multiple_assignments']="避免此类操作。建议升级数据库版本至v2.2 Build 10 PSU 18 及以上版本规避该风险"
	fi
	wResult "WARNING" multiple_assignments
	wDetail "风险项详情:\n  在同一个连接中多次重复的@var赋值会导致内存泄漏" multiple_assignments
}


get_pbe_view_query_check(){
	risk_arr+=("pbe_view_query")
	risk_dict['pbe_view_query']="pbe查询视图宕库风险"
	risk_suggestion['pbe_view_query']="尽量将多个where调整合并成一个，建议升级数据库版本至v2.2 Build 15 PSU 8 及以上版本规避该风险"
	wResult "WARNING" pbe_view_query
	wDetail "风险项详情:\n  当前版本中，使用pbe查询union all视图的聚合函数(count)，where语句中存在同一个字段的等值and条件或常量条件会导致宕库" pbe_view_query
}

get_create_procedure_check(){
	if [[ "${db_compatibility}" == "MSSQL" ]]; then
		risk_arr+=("create_procedure")
		risk_dict['create_procedure']="创建存储过程crash风险"
		if [[ "${build_version}" == "15" ]]; then
			risk_suggestion['create_procedure']="使用exec调用存储过程时，去掉schema名即可规避。建议升级数据库版本至v2.2 Build 15 PSU 8 及以上版本规避该风险"
		else
			risk_suggestion['create_procedure']="使用exec调用存储过程时，去掉schema名即可规避。建议升级数据库版本至v3.0 Build 8 PSU 1 及以上版本规避该风险"
		fi
		wResult "WARNING" create_procedure
		wDetail "风险项详情:\n  在当前兼容性下(MSSQL)创建存储过程，若是存在连续两次的exec 调用 schema.procedure()则会触发" create_procedure
	fi
}


get_audit_dump_fail_check(){
	risk_arr+=("audit_dump_fail")
	risk_dict['audit_dump_fail']="审计转储失败风险"
	if [[ "${build_version}" == "15" ]]; then
		risk_suggestion['audit_dump_fail']="配置参数audit_stop_policy=on可临时规避，建议升级数据库版本至v2.2 Build 15 PSU 8 及以上版本规避该风险"
	else
		risk_suggestion['audit_dump_fail']="配置参数audit_stop_policy=on可临时规避，建议升级数据库版本至v3.0 Build 8 PSU 1 及以上版本规避该风险"
	fi
	wResult "WARNING" audit_dump_fail
	wDetail "风险项详情:\n  audit_directory设置为绝对路径，在审计日志达到空间限制进行转储时，会拼接原始文件的路径使用data_directory+audit_directory目录，会导致程序找不到原始文件目录报错\n会一直重复转储操作，并且在报错前会申请内存，报错时也未释放内存，从而导致内存一直累加，最终会导致无法连接数据库" audit_dump_fail
}

get_auto_increment_dump_check(){
	risk_arr+=("auto_increment_dump")
	risk_dict['auto_increment_dump']="自增列表导出导入风险"
	if [[ "${build_version}" == "15" ]]; then
		risk_suggestion['auto_increment_dump']="建议升级数据库版本至v2.2 Build 15 PSU 8 及以上版本规避该风险"
	else
		risk_suggestion['auto_increment_dump']="建议升级数据库版本至v3.0 Build 8 PSU 1 及以上版本规避该风险"
	fi
	wResult "WARNING" auto_increment_dump
	wDetail "风险项详情:\n  在当前版本使用vb_dump -a(仅数据)导出auto_increment列创建的表时，表信息没有记录autoinc对应的sequence名字，导致sequence没有被忽略，最后导致导入报错" auto_increment_dump
}

get_publication_drop_and_add_partition_check(){
	risk_arr+=("publication_drop_and_add_partition")
	risk_dict['subscription_drop_and_add_partition']="创建订阅后增删分区风险"
	if [[ "${build_version}" == "15" ]]; then
		risk_suggestion['publication_drop_and_add_partition']="建议避免此类操作,升级数据库版本至v2.2 Build 15 PSU 8 及以上版本规避该风险"
	else
		risk_suggestion['publication_drop_and_add_partition']="建议避免此类操作,升级数据库版本至v3.0 Build 8 PSU 1 及以上版本规避该风险"
	fi
	wResult "WARNING" publication_drop_and_add_partition
	wDetail "风险项详情:\n  当前版本在创建发布后若是增删hash分区会导致数据库实例crash" publication_drop_and_add_partition
}

get_distinct_crash_check(){
	risk_arr+=("distinct_crash")
	risk_dict['distinct_crash']="distinct查询宕库风险"
	local track_stmt_stat_level=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show track_stmt_stat_level;")
	local query_dop=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show query_dop;")
	if [[ "${build_version}" == "15" ]]; then
		risk_suggestion['distinct_crash']="建议调整query_dop=1或track_stmt_stat_level='off,L0'<br>升级数据库版本至v2.2 Build 15 PSU 8 及以上版本规避该风险"
	else
		risk_suggestion['distinct_crash']="建议调整query_dop=1或track_stmt_stat_level='off,L0'<br>升级数据库版本至v3.0 Build 8 PSU 1 及以上版本规避该风险"
	fi
	wResult "WARNING" distinct_crash
	wDetail "风险项详情:\n  在query_dop>1并且track_stmt_stat_level级别大于L0，执行distinct查询会导致宕库\n当前参数设置:\n全局query_dop=${query_dop}\ntrack_stmt_stat_level='${track_stmt_stat_level}'" distinct_crash
}

get_2215_demote_reload_down_check(){
	local enable_huge_pages=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show enable_huge_pages;")
	if [[ "${enable_huge_pages}" == "on" ]]; then
		risk_arr+=("2215_demote_reload_down")
		risk_dict['2215_demote_reload_down']="启用大页主备切换风险"
		risk_suggestion['2215_demote_reload_down']="切换后人工重启可规避。建议升级数据库版本至v2.2 Build 15 PSU 9 及以上版本"
		wResult "WARNING" 2215_demote_reload_down
		wDetail "风险项详情:\n  集群启用大页，HAS集群执行switchover操作后，新备库再执行vb_ctl reload大概率会导致新备库宕机" 2215_demote_reload_down
	fi
}


get_308_switchover_core_check(){
	risk_arr+=("308_switchover_core")
	risk_dict['308_switchover_core']="切换主备core风险"
	risk_suggestion['308_switchover_core']="建议升级至v3.0 build 8 PSU1及以上版本规避该风险"
	wResult "WARNING" 308_switchover_core
	wDetail "风险项详情:\n  执行switchover时，demote的节点有较大概率触发bug，触发后会使switchover的时间变长，并且多出一个coredump" 308_switchover_core
}

# 全版本通用风险
get_snapshot_vacuum_check() {
	wdr_snapshot_auto_vacuum_full=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show wdr_snapshot_auto_vacuum_full;")
	if [[ "${wdr_snapshot_auto_vacuum_full}" != "on" ]]; then
		risk_arr+=("snapshot_vacuum")
		risk_dict['snapshot_vacuum']="WDR快照Vacuum性能风险"
		risk_suggestion['snapshot_vacuum']="如确认无需求，关闭关闭wdr_snapshot_auto_vacuum_full参数"
		wResult "WARNING" snapshot_vacuum
		wDetail "风险项详情:\n  wdr_snapshot_auto_vacuum_full参数开启后会以每小时一次频率重建所有快照表，同时产生大量xlog日志，导致磁盘使用率高甚至写满，导致数据库异常。" snapshot_vacuum
	fi
}


##############################

get_225_risk(){
	patch_version="${five_version}"
	get_xlog_stacking_check
	get_225_data_loss_check
	get_225_dump_error_check
	get_225_standby_slow_check
}

get_2210_risk(){
	#2210 于psu11后支持vb_version()函数
	if [[ "${commit_version}" -ge "15917" ]]; then
		patch_version=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select vb_version();" |head -n 4 |tail -n 1 |awk -F ':' '{print $2}' )
	else
		case ${commit_version} in

		"9104") patch_version="0"
				;;
		"9662") patch_version="1"
				;;
		"10236") patch_version="2"
				;;
		"10384") patch_version="3"
				;;
		"10603") patch_version="4"
				;;
		"11033") patch_version="5"
				;;
		"12019") patch_version="6"
				;;
		"12635") patch_version="7"
				;;
		"13266") patch_version="8"
				;;
		"13573") patch_version="9"
				;;
		"14301") patch_version="10"
				;;
		"15020") patch_version="11"
				;;
		esac
	fi

	for risk in "${!risk_functions_2210[@]}"; do
		fix_version=${risk_functions_2210[$risk]}
		if [[ "${fix_version}" -gt "${patch_version}" ]]; then
			$risk
		fi
	done

	#2210版本均存在的风险，需要升级至2215修复
	get_2210_view_failure_check
	get_2210_jdbc_unable_query_check
	get_2210_data_exception_check
	get_parallel_update_down_check
	get_query_error_check
	get_2210_standby_slow_check
	get_parallel_restore_check
}


get_2215_risk(){
	patch_version=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select vb_version();" |head -n 4 |tail -n 1 |awk -F ':' '{print $2}' )
	for risk in "${!risk_functions_2215[@]}"; do
		# echo -e "$risk"
		fix_version=${risk_functions_2215[$risk]}
		if [[ "${fix_version}" -gt "${patch_version}" ]]; then
			$risk
		fi
	done

	# 2215均存在(暂未修复)
	get_procedure_loop_query_dop_check
	get_2215_dump_disable_primary_key_check
}


get_308_risk(){
	patch_version=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select vb_version();" |head -n 4 |tail -n 1 |awk -F ':' '{print $2}' )
	for risk in "${!risk_functions_308[@]}"; do
		# echo -e "$risk"
		fix_version=${risk_functions_308[$risk]}
		if [[ "${fix_version}" -gt "${patch_version}" ]]; then
			$risk
		fi
	done
}

get_all_version_risk() {
	get_snapshot_vacuum_check
}

##############################

midver=0
buildnum=0

get_failover_vip_check() {
	risk_arr+=("failover_vip")
	risk_dict['failover_vip']="主备切换VIP无法连接风险"
	risk_suggestion['failover_vip']='HAS V3.2暂无解决方案，HAS V1.5修改回调脚本：<br>sudo /usr/sbin/arping -c 3 -I ${VIPDEV} -s ${VIP}  ${GETWAY}'
	wResult "WARNING" failover_vip
	wDetail "风险项详情:\n  当服务器IP与应用IP不为同一网段时，主备切换arp之后，不同网段无法连接到VIP"
}

get_identifier_switchover_check() {
	if [[ "${buildnum}" -le 36 ]]; then
		dn_identifier=$(su - ${DB_USER} -c "source ~/.bashrc;LANG=en_US.UTF8  pg_controldata" | grep 'system identifier' | awk '{print $4}' | grep -E '^[0-9]+$')
		identifier_length=$(echo -n "${dn_identifier}" | wc -c)
		if [[ ${identifier_length} -le 10 ]]; then
			risk_arr+=("identifier_switchover")
			risk_dict['identifier_switchover']="主备频繁切换风险"
			risk_suggestion['identifier_switchover']="建议升级到HAS V1.2 2024123111以上版本"
			wResult "WARNING" identifier_switchover
			wDetail "风险项详情:\n  当前版本HAS在数据库实例系统标识小于10位或存在非数字字符时，集群的主备会一直频繁切换，导致业务不可用。"
		fi
	fi
}

get_cm_risk() {
	midver=$(echo "${highVersionInfo}" | grep -oP 'V\d+\.\K\d+(?=\.|\s|$)')
	if [[ ${has_build} -eq 2 ]]; then
		get_failover_vip_check
	fi
	if [[ ${has_build} -eq 5 ]]; then
		:
	fi
}

get_patroni_risk() {
	midver=$(echo "${lowVersionInfo}" | grep -oP 'v\d+\.\K\d+')
	buildnum=$(echo "${lowVersionInfo}" | grep -oP 'build\s+\K\d+')
	if [[ ${midver} -eq 2 ]]; then
		get_identifier_switchover_check
	fi
	if [[ ${midver} -eq 4 ]]; then
		# 目前暂无HAS1.4告警项
		:
	fi
	if [[ ${midver} -eq 5 ]]; then
		# 目前暂无HAS1.5告警项
		:
	fi
}

get_has_risk() {
	if [[ $is_cluster'x' == 'truex' ]]; then
		if [[ "${cluster_version}" -gt 1 ]]; then
			get_cm_risk
		else
			get_patroni_risk
		fi
	fi
}

##############################

db_compatibility="" #仅2215做相关判断
patch_version=""
get_db_version_risk(){
	echo -e "#################  版本高风险项检查  ################# "
	db_compatibility=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "show sql_compatibility;")
	if [[ "${big_actual_version}" < "3" ]]; then

		if [[ "${build_version}" -ge "15" ]]; then
			get_2215_risk
		elif [[ "${build_version}" -eq "10" ]]; then
			get_2210_risk
		elif  [[ "${build_version}" -eq "5" ]]; then
			get_225_risk
		else
			# 之外的版本不检查
			risk_arr+=("no_checkup")
			risk_dict['no_checkup']="高风险检查项"
			risk_suggestion['no_checkup']="当前版本非正式版本，不进行相关检查"
			wResult "NORMAL" no_checkup
			wDetail "当前版本非正式版本，不进行相关检查" no_checkup
		fi
	else
		# 308
		echo -e "${build_version}"
		patch_version=$(vsql -W $PGPASSWORD --pset=pager=off -q -A -t -c "select vb_version();" |head -n 4 |tail -n 1 |awk -F ':' '{print $2}' )
	fi
}

get_file_size_2GB_check() {
	echo -e "#################  数据目录文件大小检查  ################# "
	risk_arr+=("file_size_2GB")
	risk_dict['file_size_2GB']="数据目录文件大小检查"
	risk_suggestion['file_size_2GB']="建议将超过2GB的文件移动至数据目录之外的目录"

	if [[ "${is_streams}" == "true" ]]; then

		all_small=true
		large_files=()
		large_files_str=""

		total_size=$(du -sb "$PGDATA" 2>/dev/null | cut -f1)
		if [ "$total_size" -lt 2147483648 ]; then
			wResult "NORMAL" file_size_2GB
			wDetail "当前环境数据目录总大小小于2GB，无需检查单个文件" file_size_2GB
			return
		fi


		# 用临时文件存放所有候选文件列表
		tmpfile=$(mktemp) || exit 1

		# 找出在“大”目录下的所有文件（prune 掉小目录）
		find "$PGDATA" \
		-type d -exec sh -c '
			dir_size=$(du -sb "$1" | cut -f1)
			[ "$dir_size" -lt 2147483648 ] && exit 0 || exit 1
		' sh {} \; -prune -o -type f -print >"$tmpfile"

		# 遍历每个文件，检查单文件大小
		while IFS= read -r file; do
			[ ! -f "$file" ] && continue
			size=$(stat -c %s "$file" 2>/dev/null)
			[ -z "$size" ] && continue

			if [ "$size" -ge 2147483648 ]; then
				large_files+=("$file")
				large_files_str="${large_files_str}${file} (大小: $((size/1024/1024)) MB)\n"
				all_small=false
			fi
		done <"$tmpfile"


		# 清理临时文件
		# rm -f "$tmpfile"

		wDetail "风险项详情:\n  若是数据目录或其子目录存在大于等于2GB的文件会导致备库重建失败\n" file_size_2GB

		if [ "${#large_files[@]}" -gt 0 ]; then
			wResult "WARNING" file_size_2GB
			wDetail "当前环境数据目录存在大于2GB的文件:\n${large_files_str}" file_size_2GB
		else
			wResult "NORMAL" file_size_2GB
			wDetail "当前环境数据目录未找到大于2GB的单个文件" file_size_2GB
		fi
	else
	wDetail "风险项详情:\n  若是数据目录或其子目录存在大于等于2GB的文件会导致备库重建失败\n" file_size_2GB
	wDetail "当前环境为单节点，不检查数据目录文件大小" file_size_2GB
	wResult "NORMAL" file_size_2GB
	fi
}

get_hba_cover_check(){
	echo -e "#################  pg_hba被覆盖风险检查  #################"
	risk_arr+=("hba_cover")
	risk_dict['hba_cover']="pg_hba覆盖风险检查"
	risk_suggestion['hba_cover']="尽量避免hba规则被覆盖"

	is_covered=false
	declare -a rules
	declare -A cover_groups
	index=0
	cover_string=''
	wDetail "风险项详情:\n  若是集群中主备节点之间的规则被覆盖，则导致集群增量build异常，每发生一次切换都需要进行一次全量同步" hba_cover

	# 读取pg_hba.conf文件，仅获取host规则
	while IFS= read -r line; do
		[[ "$line" =~ ^#|^$|^local ]] && continue
		read -r type db user address method <<< "$line"
		rules["$index"]="$type $db $user $address $method"
		((index++))
	done < "$PGDATA/pg_hba.conf"

	# 检查规则覆盖情况
	for ((i=0; i<index; i++)); do
		current_rule="${rules[$i]}"
		IFS=' ' read -r current_type current_db current_user current_address current_method <<< "$current_rule"

		for ((j=0; j<i; j++)); do
			prev_rule="${rules[$j]}"
			IFS=' ' read -r prev_type prev_db prev_user prev_address prev_method <<< "$prev_rule"

			if { [[ "$prev_db" == "all" && "$current_db" == "all" ]] || \
				[[ "$prev_db" == "replication" && "$current_db" == "replication" ]]; } && \
			[[ "$prev_user" == "all" || "$prev_user" == "$current_user" ]]; then

				# 检查IPv4
				if [[ "$current_address" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ]] &&
				[[ "$prev_address" == "0.0.0.0/0" || "$prev_address" == "$current_address" ]]; then
					is_covered=true
					if [[ -z "${cover_groups[$j]}" ]]; then
						cover_groups["$j"]="$j"
					fi
					cover_groups["$j"]+=" $i"
					break
				fi

				# 检查IPv6
				if [[ "$current_address" =~ ^[0-9a-fA-F:]+ ]] &&
				[[ "$prev_address" == "::/0" || "$prev_address" == "$current_address" ]]; then
					is_covered=true
					if [[ -z "${cover_groups[$j]}" ]]; then
						cover_groups["$j"]="$j"
					fi
					cover_groups["$j"]+=" $i"
					break
				fi
			fi
		done
	done

	if [[ "$is_covered" = true ]]; then
		wResult "ERROR" hba_cover
		cover_string="检查结果:\n"

		group_counter=1

		# 遍历所有冲突组
		for group_leader in "${!cover_groups[@]}"; do
			IFS=' ' read -ra covered_rules <<< "${cover_groups[$group_leader]}"
			group_leader_rule="${rules[$group_leader]}"

			cover_string+="\n冲突组 ${group_counter} - 主规则($group_leader): $group_leader_rule\n"
			cover_string+="  覆盖了以下规则:\n"

			for rule_idx in "${covered_rules[@]}"; do
				[[ "$rule_idx" == "$group_leader" ]] && continue
				cover_string+="    - 行($rule_idx): ${rules[$rule_idx]}\n"
			done

			((group_counter++))
		done

		wDetail "$cover_string" hba_cover
	else
		wResult "NORMAL" hba_cover
		wDetail "无被覆盖的规则" hba_cover
	fi
}

os_check(){
	echo -e "\033[93m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                        操作系统信息                     |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"

	get_cpu_info
	get_cgroup_cpu_config
	get_total_mem_info
	get_os_dbuser_expire
	get_kernel_para
	get_resource_limit
	get_selinux
	get_transparent_hugepage
	get_hugepage
	get_cpu_used
	get_mem_info
	get_disk_info
	get_net_io
	get_cron
	get_restart_time
	get_sys_log
	get_os_user_expire
}

db_check(){
	echo -e "\033[93m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                         数据库信息                      |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"

	echo -e "\033[32m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                    1. 集群状态检查                      |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"

	get_cluster_routine_check
	get_sync_exception_check
	get_time_sync_check
	get_sync_latency_check
	get_switchover_time_check
	get_repl_slot_status_check
	get_recent_has_log_check
	get_has_lib_check
	get_recent_dcs_log_check

	echo -e "\033[32m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                   2. 业务连续性检查                     |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"

	# 2. 业务连续性检查
	get_db_version_status
	get_db_info
	get_db_instance_status
	get_db_conn_check
	get_db_backup_status
	get_db_archive_status
	get_db_total_memory_detail
	get_db_memory_transaction
	get_session_memory_detail
	get_recent_db_log
	get_cache_hit_ratio
	get_db_extension
	get_db_long_tranction
	get_db_slow_sql

	echo -e "\033[32m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                   3. 数据库参数检查                     |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"

	# 3. 数据库参数检查
	get_config_file
	get_db_role_setting
	get_db_conn_param
	get_db_mem_param
	get_db_xlog_param
	get_db_passwd_param
	get_db_autoacuum_param_check
	get_db_query_dop
	get_db_log_param_check
	get_db_temp_file_limit

	echo -e "\033[32m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                    4. 容量资源检查                      |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"

	# 4. 容量资源检查
	get_db_databases_size
	get_db_table_fragment
	get_db_table_count
	get_db_idx_fragment
	get_db_log_dir_usage_rate
	get_db_xlog_check
	get_db_xlog_total_size
	get_db_tbs_usage_rate
	get_db_dir_usage_rate
	get_db_cbm_dir_usage
	get_backup_dir_usage_rate

	echo -e "\033[32m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                    5. 安全规范检查                      |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"
	# 5. 安全规范检查
	get_file_count_check
	get_oom_risk_check
	get_keyword_obj_name
	get_statistical_info_check
	get_language_env
	get_db_passwd_check
	get_db_superuser_auth_check
	get_db_sql_inject_check
	get_db_unused_idx_check
	get_db_invalid_idx_check
	get_db_license_check
}

risk_check(){

	echo -e "\033[93m|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|"
	echo -e "|                         高风险项信息                    |"
	echo -e "|+++++++++++++++++++++++++++++++++++++++++++++++++++++++++|${NC}"
	get_hba_cover_check
	get_file_size_2GB_check
	get_db_version_risk
	get_has_risk
}

if [[ "$MODE" == "os" ]]; then
    os_check
elif [[ "$MODE" == "db" ]]; then
    db_check
else
    os_check
    db_check
fi
if [[ "${risk_enable}" == "true" ]]; then
	echo -e "${GREEN}已开启高风险检查项${NC}"
	risk_check
fi



################################## HTML 部分 ##################################


declare -A os_dict db_dict os_suggestion db_suggestion

os_arr=( "kernel_para" "resource_limits" "selinux" "transparent_hugepage" "hugepage" "cpu" "cgroup_cpu_config" "mem_info" "disk" "net" "crontab" "reboot" "syslog" "cpu_info" "os_user_expire" )

os_dict=(
	['kernel_para']="内核参数配置"
	['resource_limits']="资源限制配置"
	['selinux']="selinux配置"
	['transparent_hugepage']="透明大页配置"
	['hugepage']="标准大页配置"
	['cpu']="cpu使用率"
	['mem_info']="内存使用情况"
	['disk']="硬盘使用情况"
	['net']="网络IO" #
	['crontab']="定时任务"
	['reboot']="主机重启时间"
	['syslog']="系统日志异常" #
	['cpu_info']="CPU架构"
	['os_user_expire']="OS用户密码过期检查"
	['cgroup_cpu_config']="cgroup CPU配置"
)

db_arr=( "cluster_routine" "sync_exception" "time_sync" "sync_latency" "switchover_time" "repl_slot" "has_log" "has_lib_check" "dcs_log"
	"db_version" "db_info" "db_instance" "db_conn" "db_backup" "db_archive" "db_total_memory" "db_memory_transaction" "session_memory_larger_than_1G" "recent_db_log" "cache_hit" "db_extension" "db_long_tranction" "db_slow_sql"
	"db_config" "db_role_setting" "db_conn_param" "db_mem_param" "db_xlog_param" "db_passwd_param" "db_autoacuum_param" "db_query_dop" "db_log_param" "db_temp_file_limit"
	"db_databases_size" "db_table_fragment" "db_table_count" "db_idx_fragment" "db_xlog_check" "db_xlog_total_size" "db_log_dir_usage" "db_tbs_usage_rate" "db_dir_usage_rate" "db_cbm_dir_usage" "backup_dir_usage"
	"file_count" "oom_risk_check" "keyword_obj" "statistical_info" "language_env" "db_passwd_check" "db_superuser_auth_check" "db_sql_inject_check" "db_unused_idx_check" "db_invalid_idx_check" "db_license_check"
)



db_dict=(
	#1. 集群状态检查
	['cluster_routine']="集群常规检查"
	['sync_exception']="同步异常检查" #
	['time_sync']="时间差异检查"
	['sync_latency']="同步延迟检查"
	['switchover_time']="近期切换检查"
	['repl_slot']="复制槽异常检查"
	['has_log']="近期HAS日志检查" ####
	['has_lib_check']="HAS依赖检查"
	['dcs_log']="近期DCS日志检查" #

	# 2. 业务连续性检查
	['db_version']="数据库版本信息检查" #
	['db_info']="数据库信息检查" #
	['db_instance']="实例状态检查" #
	['db_conn']="数据库连接检查"
	['db_backup']="备份状态检查"
	['db_archive']="归档状态检查"
	['db_total_memory']="数据库内存检查"
	['db_memory_transaction']="超大内存会话检查"
	['session_memory_larger_than_1G']="数据库进程检查"
	['recent_db_log']="近期数据库日志检查"
	['cache_hit']="缓存命中率检查"
	['db_extension']="插件检查"
	['db_long_tranction']="长事务检查"
	['db_slow_sql']="慢SQL检查"

	# 3. 数据库参数检查
	['db_config']="配置文件检查" #
	['db_role_setting']="定制参数检查" #
	['db_conn_param']="连接参数检查" #
	['db_mem_param']="内存参数检查"
	['db_xlog_param']="xlog参数检查"
	['db_passwd_param']="密码参数检查"
	['db_autoacuum_param']="autovacuum参数检查"
	['db_query_dop']="并行参数检查" #
	['db_log_param']="log参数检查"
	['db_temp_file_limit']="临时文件参数检查" #

	# 4. 容量资源检查
	['db_databases_size']="数据库容量检查" #
	['db_table_fragment']="表碎片检查"
	['db_table_count']="表数量检查"
	['db_idx_fragment']="索引碎片检查"
	['db_xlog_check']="xlog日志检查"
	['db_xlog_total_size']="xlog日志总大小检查"
	['db_log_dir_usage']="日志目录使用率过高检查"
	['db_tbs_usage_rate']="表空间使用率过高检查"
	['db_dir_usage_rate']="数据库目录使用过高检查"
	['db_cbm_dir_usage']="cbm目录使用率过高检查"
	['backup_dir_usage']="备份目录使用率过高检查"

	# 5. 安全规范检查
	['file_count']="文件数检查" #
	['oom_risk_check']="OOM风险检查"
	['keyword_obj']="关键字对象名检查"
	['statistical_info']="统计信息检查"
	['language_env']="语言环境检查"
	['db_passwd_check']="数据库用户密码过期检查"
	['db_superuser_auth_check']="业务账号权限检查"
	['db_sql_inject_check']="SQL注入风险检查"
	['db_unused_idx_check']="未使用索引检查"
	['db_invalid_idx_check']="失效索引检查"
	['db_license_check']="数据库LICENSE检查"

)






os_suggestion=(
	['kernel_para']="sysctl -a 显示的/proc/sys相关内核的运行参数如上，主要检查swappiness、kernel_shmall、kernel_shmmax参数。<br>swappiness的建议值为10，最大限度使用物理内存。<br>kernel.shmall表示使用的共享内存的总页数大小限制(建议设置内存的80%，单位page，查看page大小 getconf PAGE_SIZE)<br>kernel_shmmax参数单个共享内存段的最大尺寸,建议设置为物理内存的50%"
	['resource_limits']="/etc/security/limits.conf文件限制着用户可以使用的最大文件数，最大线程，最大内存等资源使用量，对数据库用户需要放松对应的资源限制<br>参考参数如下：<br>vastbase soft nproc unlimited<br>vastbase hard nproc unlimited<br>vastbase soft nofile 102400<br>vastbase hard nofile 102400<br>vastbase soft stack unlimited<br>vastbase hard stack unlimited<br>vastbase soft core unlimited<br>vastbase hard core unlimited<br>vastbase soft memlock unlimited<br>vastbase hard memlock unlimited"
	['selinux']="SELINUX全称为Security Enhanced Linux ，是对系统安全级别更细粒度的设置。SELinux配置设置可能会与数据库CM需要的功能相冲突，所以建议关闭:<br>临时关闭: setenforce 0<br>永久关闭:<br>（1）编辑配置文件 vim /etc/selinux/config<br>（2）将SELINUX=enforcing修改为SELINUX=disabled<br>（3）重启系统reboot"
	['transparent_hugepage']="透明大页（ TransparentHugePages ）会导致数据库节点异常重启或性能问题，建议关闭:<br>vi /etc/systemd/system/disable-thp.service<br>[Unit]<br>Description=Disable Transparent Huge Pages (THP)<br><br>[Service]<br>Type=simple<br>ExecStart=/bin/sh -c \"echo 'never' > /sys/kernel/mm/transparent_hugepage/enabled \&\& echo 'never' > /sys/kernel/mm/transparent_hugepage/defrag\"<br>[Install]<br>WantedBy=multi-user.target"
	['hugepage']="标准大页配置参数，VastbaseG100数据库不支持大页，建议关闭<br>Postgres数据库或VastbaseE100，当shared_buffer大于32GB时候，建议配置大页"
	['mem_info']="操作系统可用内存需要保证在合理范围内，建议大于40%,严重程度为：<br>WARNING:小于40%<br>ERROR:小于20%"
	['cpu']="操作系统CPU使用控制在合理范围，建议小于70%，严重程度:<br>WARNING:70%<br>ERROR:80%<br>FATAL:90%"
	['disk']='首先关注在生产环境有没有分盘，生产环境建议数据目录和备份目录单独分盘，其次关注磁盘使用率，磁盘使用率过大，将影响数据库运行的稳定性<br>建议根目录及数据盘使用率不超过80%，如超过90%，需要及时扩容,可使用root用户执行du -sh /*查看根目录空间使用情况<br><a class="gotodisk" href="#disk" id="backLink" >若是从别的项跳转至该项，则点击此处返回</a>'
	['net']="网络IO的检查，需要保证稳定性，不稳定的网络可能对数据同步、集群运行有不利的影响"
	['crontab']="数据库备份很重要，对数据库安全有极大影响，生产环境需要重点确认备份是否存在，建议配置定时备份任务。<br>同时建议配置自动清理运行日志以及清理pg_cbm目录:<br>55 23 * * 0 find /数据库目录/pg_log/ -name 'postgresql-*' -mtime +30 -delete<br>55 23 * * 0 find /数据库目录/pg_cbm/ -name 'pg_xlog_*' -mtime +7 -delete"
	['reboot']="90天内重启过的主机系统建议检查是否为计划内重启，如否，进一步检查系统日志进行排查"
	['syslog']="系统日志错误信息，如果有FATAL、ERROR级别及OOM信息需要重点关注，并进一步排查影响，保证操作系统稳定性"
	['cpu_info']="CPU信息，包括了架构、品牌、核数等，常见CPU架构为x86及ARM架构"
	['os_user_expire']="若是用户密码已过期或是接近过期，请及时重置密码。<br>或是调整用户密码过期时间：chage -m 0 -M 99999(过期天数，99999为永不过期) -E -1 <用户名> <br>如果不再需要该用户，可将用户删除: userdel <用户名>"
	['cgroup_cpu_config']="cgroup CPU配置检查，如曾经进行过资源扩容，cgroup可能仍旧将CPU资源限制在原有的范围内，导致没有充分利用CPU资源。<br>建议扩容后修改cgroup配置文件：/sys/fs/cgroup/cpuset/Gaussdb:vastbase/cpuset.cpus"
)
db_suggestion=(
	#1. 集群状态检查
	['cluster_routine']="常规集群检查，需要保证所有组件正常运行"
	['sync_exception']="检查集群同步状态，存在同步异常情况时，会影响数据库集群运行安全，建议检查集群日志进一步排查同步异常原因，<br>select * from pg_replication_slots pss where active='f'" #
	['time_sync']="集群中要求时间保持一致，否则存在集群异常的风险"
	['sync_latency']="集群延迟，会产生数据库xlog文件堆积，堆积过多会对数据库磁盘资源过多占用，并影响数据库运行安全。如果延迟过大，超过1GB，建议从网络、复制槽状态来排查问题。<br>检查复制延迟的命令：SELECT
	usename, application_name, client_addr, client_hostname, client_port, backend_start, state, sync_state,
	pg_xlog_location_diff(A.c1, receiver_replay_location) /(1024 * 1024) AS slave_latency_MB,
	pg_xlog_location_diff(A.c1, sender_sent_location) /(1024 * 1024) AS send_latency_MB,
	pg_xlog_location_diff(A.c1, receiver_flush_location) /(1024 * 1024) AS flush_latency_MB,
	now()::timestamptz AS query_time
	FROM pg_stat_replication, pg_current_xlog_location() AS A(c1);"
	['switchover_time']="显示上次数据库节点发生切换时间，如果集群在一周内发生过切换，建议检查集群日志做进一步排查，并查看切换时间点的网络、磁盘IO、CPU、内存使用情况"
	['repl_slot']="复制槽状态为false时会导致集群复制发生延迟 ，从而可能导致数据库xlog文件可能堆积，堆积过多对数据库磁盘资源占用较大，并影响数据库运行安全。建议：<br>1、检查cdc工具是否存在或异常<br>2、释放异常复制槽，减少磁盘使用<br>  select pg_drop_replication_slot(slot_name) from pg_replication_slots pss where active='f' ;<br>3、检查网络是否异常"
	['has_log']="近期HAS日志检查，HAS日志是数据库集群运行正常的重要记录，请详细检查HAS日志是否有报错信息，及时排查，保证集群运行正常，如果非集群没有配置has组件，建议升级为集群状态"
	['has_lib_check']="HAS版本若是低于V1.2.0 Build 17，则依赖存放位置为tmp目录下，可能会出现误删导致HAS故障，建议升级HAS版本或是配置tmp排除规则：<br>echo \"X /tmp/_MEI*\" >> /usr/lib/tmpfiles.d/tmp.conf"
	['dcs_log']="近期DCS日志检查，DCS日志是数据库集群运行正常的重要记录，请详细检查DCS日志是否有报错信息，防止因磁盘、网络、ntpd等问题导致集群异常" #

	# 2. 业务连续性检查
	['db_version']="数据库版本检查，建议升级到最新的补丁，如为大版本升级（如Vastbase G100 2.2.5 --> Vastbase G100 2.2.10），建议做充分稳定性测试和业务测试后再进行大版本升级" #
	['db_info']="数据库信息检查"
	['db_instance']="近期有重启过的数据库，检查是否为计划内的重启，如果否，建议检查集群日志和数据库日志进行进一步排查，保证集群和数据库的稳定性" #
	['db_conn']="如果数据库的连接数过大，需要检查一下业务和数据库的资源情况，调整相关的连接参数。<br>当前连接数占总连接数的80%以下为normal，80%~90%为warnning，90%~100%为fatal"
	['db_backup']="检查备份情况，此次检查主要检查vb_probackup备份工具的备份情况，是否有备份和最近备份是否成功，如果最近备份成功时间超过备份策略时间要求，则需要进一步检查备份日志进行排查"
	['db_archive']="数据库归档文件是容灾的重要对象，生产环境需要检查归档是否配置。<br>如果存在归档失败，检查归档失败原因(归档是否开启、归档命令、归档目录路径、目录空间，是否本地归档)<br>归档目录下没有找到当天归档文件则判断为FATAL<br>如果有远程归档，会自动ssh远程检查，如果没有配置免密，则ssh检查失败<br>检查本地和远程当天产生归档文件，最新归档文件产生时间不在1个小时之内会提示为WARNING,如果归档目录里最旧文件日期超过15天，则需要检查是否配置定期清理归档"
	['db_total_memory']="数据库内存检查，数据库使用过多的内存容易导致操作系统内存不足，引起异常甚至宕机风险，检查pg_total_memory_detail视图中的使用情况<br>process_use_rate: 进程使用的内存与最大进程内存的比率<br>dynamic_use_rate: 动态内存使用量与最大动态内存的比率<br>dynamic_peak_rate: 动态内存使用峰值与最大动态内存的比率<br>shared_use_rate: 共享内存使用量与最大共享内存的比率<br>内存使用建议小于对应的总内存的75%"
	['db_memory_transaction']="数据库中超过200MB的会话检查"
	['session_memory_larger_than_1G']="数据库不建议单个进程内存使用超过1GB，如存在此类进程，需要根据业务实际运行情况分析，对此类进程进行清理"
	['recent_db_log']="数据库日志无异常报错是数据库运行稳定的表现，日志中需要重点检查近期的FATAL、ERROR报错信息，如存在此类错误信息，进一步排查报错原因及影响"
	['cache_hit']="检查数据库缓存命中率，如果数据库的缓存命中过低，可能是由于内存参数配置不合理或业务应用不合理导致，建议缓存命中率大于90%<br>建议检查shared_buffers参数设置的是否合理与是否存在膨胀"
	['db_extension']="数据库插件的使用，需要根据业务实际使用需求进行安装，常用标准化数据库插件包括：<br>pg_stat_statements<br>plpgsql<br>security_plugin"
	['db_long_tranction']="数据库长事务可能会引起业务阻塞、系统资源不足，严重影响业务系统性能，甚至导致数据库宕机。<br>如果数据库中存在>30min的长事务，根据业务实际情况，进行优化或清理<br>select * from pg_stat_activity where state<>'idle' and datname not in ('vastbase','postgres','template0','template1') and now()-xact_start > interval '30 min'  order by xact_start"
	['db_slow_sql']="数据库存在慢SQL可能会引起业务阻塞、系统资源不足，甚至严重影响业务系统性能，针对这些慢SQL，建议定期进行抓取及优化<br>select pg_get_userbyid(stat.userid) as userid,db.datname,stat.query,stat.calls,stat.total_time/stat.calls as per_time from pg_stat_statements stat left outer join pg_database db on stat.dbid=db.oid  where db.datname not in ('vastbase','postgres','template0','template1') and per_time >1000 order by per_time desc"

	# 3. 数据库参数检查
	['db_config']="配置文件检查" #
	['db_role_setting']="定制参数检查" #
	['db_conn_param']="该参数是数据库最大连接数配置，连接数过小，将影响业务使用，连接数过大，将占用过多的系统资源，合理配置该参数尤为重要。<br>连接数过小，以数据库日志最近一周出现too many clients为依据<br>连接数过大，以设置的连接数数量*4096>内存的一半为依据<br>监听地址 listen_addresses应为*或0.0.0.0" #
	['db_mem_param']="内存参数合理性检查，对于存在不合理的内存参数将影响数据库稳定运行，甚至严重会导致OOM，以下内存参数建议参考标准化文档进行配置：<br>enable_memory_limit=on<br>60%主机内存≤max_process_memory≤80%主机内存<br>10%主机内存≤shared_buffers≤40%主机内存<br>60%主机内存≤effective_cache_size≤80%主机内存<br>16MB≤wal_buffers≤1GB<br>maintenance_work_mem ≤ 物理内存* 0.15 / autovacuum_max_workers"
	['db_xlog_param']="归档参数合理性检查，对于存在不合理的归档参数将影响数据库的归档，或导致归档膨胀及失败，参数检查如下：<br>128 ≤wal_keep_segments ≤ 1024<br>checkpoint_timeout>=15min<br>archive_mode=on"
	['db_passwd_param']="密码有效性参数检查，对于存在不合理的参数可能会导致用户无法登陆,建议有效性配置如下：<br>password_effect_time=36500<br>password_force_alter=off<br>failed_login_attempts≥10"
	['db_autoacuum_param']="autovacuum自动清理参数配置，建议配置如下<br>建议：<br>1）autovacuum_max_workers: 5 - 12<br>2）autovacuum =on <br>3）autovacuum_mode = mix"
	['db_query_dop']="query_dop是并行参数，目前建议改参数配置为1，不做修改" #
	['db_log_param']="开启日志记录能协助进行数据库异常报错定位，建议开启数据库日志记录,建议：<br>1）logging_collector：on<br>2）log_rotation_age：1440 or 1d <br>3）log_statement : ddl<br>4) log_min_messages = warning"
	['db_temp_file_limit']="该参数用来指定临时文件可占用的最大磁盘空间，不限制将有可能导致磁盘空间爆满，进而影响数据库运行，建议配置为：temp_file_limit ≤ 100GB" #

	# 4. 容量资源检查
	['db_databases_size']="数据库容量检查，根据容量情况了解业务数据分布情况" #
	['db_table_fragment']="表膨胀将会影响表的扫描时间，影响SQL执行效率，存在表膨胀现象的表，需要及时清理，建议在业务空闲时间vacuum full <表名> 回收表空间<br>检查阈值bloat_pct>50，即膨胀率大于50%告警"
	['db_table_count']="实例中表数量非常多时，autovacuum可以频繁触发，写入压力也可以频繁触发。极限情况下可能会让数据库statscollector线程持续产生300MB+的写入，影响业务性能。<br>表数量较多时，建议挂载tmpfs空间，并指定stats_temp_directory参数为挂在路径<br>检查阈值为：表数量大于10000"
	['db_idx_fragment']="索引膨胀将会影响索引的扫描时间，影响SQL执行效率，存在索引膨胀现象的表，需要及时清理<br>建议在空闲时间使用reindex index <索引名> 进行回收空间"
	['db_xlog_check']="检查生产的xlog日志增长情况，优先检查归档目录，如果不存在再检查xlog日志目录。监控xlog日志生成量，xlog日志暴增容易引起磁盘空间不足、磁盘IO等待，严重情况下会导致集群发生异常，判断检查标准为：<br>监控归档目录里的每日的xlog日志，如果最大一天是最小一天的3倍以上，则提示异常"
	['db_xlog_total_size']="检查xlog总大小，是否有需要进行清理等操作"
	['db_log_dir_usage']="日志目录使用率检查，防止日志目录使用空间过高引起磁盘空间不足，检查标准：<br>日志总量大小不超过10G<br>若是使用率过高，建议降低日志级别或是配置自动清理作业:<br>55 23 * * 0 find /数据库目录/pg_log/ -name 'postgresql-*' -mtime +30 -delete"
	['db_tbs_usage_rate']='表空间使用率过高检查，表空间使用率过高容易引起磁盘空间不足，导致数据库运行异常，检查标准：<br>表空间使用不超过90%<br><a class="gotodisk" href="#disk" onclick="changeLink('\''#db_tbs_usage_rate'\'')" )">跳转至硬盘使用情况</a>'
	['db_dir_usage_rate']='数据库目录使用过高检查，$PGDATA使用率过高容易引起磁盘空间不足，导致数据库运行异常，检查标准：<br>数据库目录使用不超过80%<br><a class="gotodisk" href="#disk" onclick="changeLink('\''#db_dir_usage_rate'\'')" )">跳转至硬盘使用情况</a>'
	['db_cbm_dir_usage']='pg_cbm目录使用率检查，为防止$PGDATA目录使用空间过高引起磁盘空间不足，请制定定时任务及时清理。<br>如: 0 1 * * * find /数据库目录/pg_cbm/ -name 'pg_xlog_*' -mtime +7 -delete'
	['backup_dir_usage']='备份目录使用率过高容易导致数据库备份失败，容易导致异常时无可用备份文件进行修复数据库，检查标准：<br>备份目录使用率不超过80%<br><a class="gotodisk" href="#disk" onclick="changeLink('\''#backup_dir_usage'\'')")">跳转至硬盘使用情况</a>'

	# 5. 安全规范检查
	['file_count']="文件数检查，文件数不足容易引起用户无法连接到数据库，配置足够的可打开文件数对数据库尤为重要，但文件数不宜超过100000,G100和openGauss可以参考<br>https://opengauss.org/zh/docs/1.0.1/docs/installation/初始化安装环境.html#配置操作系统参数" #
	['oom_risk_check']="OOM风险检查，数据库内存不足的情况下，容易触发操作系统OOM风险，导致数据库异常宕机，业务无法使用，建议检查数据库日志有无 memory alloc failed 、memory is temporarily unavailable等内存报错"
	['keyword_obj']="关键字对象名检查，业务对象中使用数据库保留关键字容易导致业务及数据库运行异常，为防止该问题的出现，建议不要使用数据库关键字作为对象字段及他用"
	['statistical_info']="正确的统计信息有利于数据库优化器选择正确的执行计划，提高SQL的执行效率，如果对象长时间无更新统计信息，则需要进行统计信息收集"
	['language_env']="语言环境检查，数据库用户LANG建议设置为en_US.UTF-8，如果为zh_cn容易导致中文显示乱码等问题"
	['db_passwd_check']="数据库用户密码过期检查，到期后，用户将无法登陆，记得修改密码，同时将密码到期时间延长到某个时间或无限时间，使用命令：<br>alter role ... VALID UNTIL 'timestamp'"
	['db_superuser_auth_check']="业务账号superuser权限检查，从数据用户管理角度，不建议普通及开发用户拥有超级用户及管理员权限"
	['db_sql_inject_check']="SQL注入风险检查，数据库调用exec_simple_query有风险，建议程序使用绑定变量规避SQL注入风险，或者程序端使用SQL注入过滤插件"
	['db_unused_idx_check']="未使用索引检查，根据实际需要，筛选和删除未使用或不常使用索引，避免索引冗余对数据库性能和资源造成影响"
	['db_invalid_idx_check']="全局索引在分区表中的失效可能导致插入操作（insert分区）忽略这些索引，从而可能引入脏数据。为避免此问题，建议进行以下步骤：<br>检查失效的索引是否为全局唯一索引。<br>使用reindex命令对失效的全局唯一索引进行重建。<br>在后续的分区操作中，确保加上update global index指令，以防止全局索引再次失效。"
	['db_license_check']="请关注数据库过期时间"
)





## 获取各类型结果
# FATAL_LIST=`grep -r -l "FATAL" $result_dir/*_result | awk -F"/" '{print $NF}' | sed s/_result//g`	
# ERROR_LIST=`grep -r -l "ERROR" $result_dir/*_result | awk -F"/" '{print $NF}' | sed s/_result//g`
# NORMAL_LIST=`grep -r -l "NORMAL" $result_dir/*_result | awk -F"/" '{print $NF}' | sed s/_result//g`
# UNKOWN_LIST=`grep -r -l "UNKOWN" $result_dir/*_result | awk -F"/" '{print $NF}' | sed s/_result//g`
# WARNING_LIST=`grep -r -l "WARNING" $result_dir/*_result | awk -F"/" '{print $NF}' | sed s/_result//g`

FATAL_LIST=()
ERROR_LIST=()
NORMAL_LIST=()
WARNING_LIST=()
UNKOWN_LIST=()
if [[ "$MODE" == "os" ]]; then
    db_arr=()
elif [[ "$MODE" == "db" ]]; then
    os_arr=()
fi

############################################
# 新增：根据模式过滤巡检项（核心）
############################################
if [[ "$MODE" == "os" ]]; then
    db_arr=()   # 清空数据库巡检
elif [[ "$MODE" == "db" ]]; then
    os_arr=()   # 清空操作系统巡检
fi



for file in "${os_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "FATAL" "$full_path" && FATAL_LIST+=("$file")
done

for file in "${db_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "FATAL" "$full_path" && FATAL_LIST+=("$file")
done

for file in "${risk_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "FATAL" "$full_path" && FATAL_LIST+=("$file")
done


for file in "${os_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "ERROR" "$full_path" && ERROR_LIST+=("$file")
done

for file in "${db_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "ERROR" "$full_path" && ERROR_LIST+=("$file")
done

for file in "${risk_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "ERROR" "$full_path" && ERROR_LIST+=("$file")
done


for file in "${os_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "NORMAL" "$full_path" && NORMAL_LIST+=("$file")
done

for file in "${db_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "NORMAL" "$full_path" && NORMAL_LIST+=("$file")
done

for file in "${risk_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "NORMAL" "$full_path" && NORMAL_LIST+=("$file")
done

for file in "${os_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "WARNING" "$full_path" && WARNING_LIST+=("$file")
done

for file in "${db_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "WARNING" "$full_path" && WARNING_LIST+=("$file")
done

for file in "${risk_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "WARNING" "$full_path" && WARNING_LIST+=("$file")
done

for file in "${os_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "UNKOWN" "$full_path" && UNKOWN_LIST+=("$file")
done

for file in "${db_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "UNKOWN" "$full_path" && UNKOWN_LIST+=("$file")
done

for file in "${risk_arr[@]}"; do
	full_path="$result_dir/${file}_result"
	[[ -f "$full_path" ]] && grep -q "UNKOWN" "$full_path" && UNKOWN_LIST+=("$file")
done


OS_INFO=`cat /etc/os-release |grep PRETTY_NAME |awk -F'=' '{print $2}'`
CPU_INFO=`echo "$cpu_info" | grep -E "Architecture|op-mode|Model name|CPU MHz"`



# 判断是 OS Check 还是 DB Check
get_type() {
	key=`echo $1 | sed s/[[:space:]]//g`
	if [[ -n ${os_dict["$key"]} ]]; then
		echo -e "OS Check"
	elif [[ -n ${db_dict["$key"]} ]]; then
		echo -e "DB Check"
	elif [[ -n ${risk_dict["$key"]} ]]; then
		echo -e "RISK Check"
	else
		echo -e "TYEP NULL"
	fi
}

get_message() {
	key=`echo $1 | sed s/[[:space:]]//g`
	if [[ -n ${os_dict["$key"]} ]]; then
		echo "${os_dict["$key"]}"
	elif [[ -n ${db_dict["$key"]} ]]; then
		echo "${db_dict["$key"]}"
	elif [[ -n ${risk_dict["$key"]} ]]; then
		echo "${risk_dict["$key"]}"
	else
		echo -e "MESSAGE NULL"
	fi
}

number=1
# 生成第二个章节内容
create_db_server_info() {
	list=($(echo "$@"))
	lastIndex=$((${#list[@]}-1))
	level=${list[lastIndex]}
	unset list[lastIndex] # 将 最后一个元素排除
	for key in ${list[*]}
	do
		type=$(get_type $key)
		message=$(get_message $key)
		create_tr5_color "$number" "$level" "$type" "$message" "$key"
		number=$(($number+1))
	done
}




create_html_css(){
	echo -e '<html>
	<head>
	<style type="text/css">
	body        {font:14px Courier New,Helvetica,sansserif; color:black; background:White; margin-left: 11px;}
	table {font:14px Courier New,Helvetica,sansserif; color:Black; background:#FFFFCC; table-layout: fixed; cborder: 1px solid #000000; border-collapse: collapse; }
	tr {font:14px Courier New,Helvetica,sansserif; color:Black; background:#FFFFCC;}
	td {font:14px Courier New,Helvetica,sansserif; color:Black; background:#FFFFCC; padding: 5;word-break: break-all;}
	th          {font:bold 16px Courier New,Helvetica,sansserif; color:White; background:#3366FF; padding:0px 0px 0px 0px;border: 1px solid #000000;}
	h2          {font:bold 18pt Courier New,Helvetica,sansserif; color: Black; padding:0px 0px 0px 0px;}
	h1          {font:bold 20pt Courier New,Helvetica,sansserif; color: #0066CC; padding:0px 0px 0px 0px;width:72% ;text-align:center;}
	.NORMAL {display: none;}

	html,body{
		scroll-behavior: smooth;
		margin: 0px;
		/*overflow: auto;*/
	}

	h3 {
		color: #F77A0B;
		font-size: 1.5em;
		display: block;
		margin-block-start: 1em;
		margin-block-end: 1em;
		margin-inline-start: 0px;
		margin-inline-end: 0px;
		font-weight: bold;
	}

	h5 {
		display: block;
		font-size: 0.83em;
		margin-block-start: 1.67em;
		margin-block-end: 1.67em;
		margin-inline-start: 0px;
		margin-inline-end: 0px;
		font-weight: bold;
	}

	.foldbtn {
		font-weight: bold;
		position: relative;
		clear: both;
		background: #F88825;
		line-height: 12px;
		border-radius: 4px;
		color:  #fff;
		cursor: pointer;
		text-align: center;
		width: 590px;
		margin-top: 5px;
		padding: 5px 0;
	}

	.detail_wrapper {
		display: flex;
		/*width: 800px;*/
		overflow: hidden;
		border-radius: 8px;
		padding: 8px ;
		/*box-shadow: 5px 5px 12px #bebebe, -5px -5px 12px #ffffff;*/
	}

	.detail_text {
		white-space: pre;
		word-break:break-all;
		flex-direction:row-reverse;
		justify-content:space-between;
		/*      display: -webkit-box;
		-webkit-line-clamp: 5;
		-webkit-box-orient: vertical;*/
		width: 100%;
		position: relative;
		line-height: 1.2;
	}
	.detail_text::before {
		content: ""; /* 这行很重要 */
		float: right;
		height: calc(100% - 171px);
	}
	.detail_text::after {
		position: absolute;
	}
	.detail_btn {
		position: relative;
		float: right;
		clear: both;
		margin-left: 20px;
		margin-top: 10em;
		padding: 0 8px;
		background: #3F51B5;
		line-height: 24px;
		border-radius: 4px;
		color:  #fff;
		cursor: pointer;
	}
	.detail_btn::before {
		content: "...";
		position: absolute;
		left: -5px;
		color: #333;
		transform: translateX(-100%)
	}
	.detail_btn::after{
		content:"展开"
	}

	.detail_exp{
		display: none;
	}
	.detail_exp:checked+.detail_text{
		max-height: none;
	}
	.detail_exp:checked+.detail_text::after{
		visibility: hidden;
	}
	.detail_exp:checked+.detail_text .detail_btn::after{
		content: "折叠"
	}
	.detail_exp:checked+.detail_text .detail_btn::before {
		visibility: hidden; /*在展开状态下隐藏省略号*/
	}
	.suggest {
		padding: 6px;
	}

	.table_foldbtn {
		text-decoration: none;
		color: #fff;
		display: inherit;
	}

	.table_foldbtn:link {
		text-decoration: none;
		color: #fff;
	}



	/*suggest*/
	.panel {
		margin-bottom: 20px;
		background-color: #ffffff;
		border: 1px solid transparent;
		border-radius: 4px;
		width: 94%;
		-webkit-box-shadow: 0 1px 1px rgb(0 0 0 / 5%);
		box-shadow: 0 1px 1px rgb(0 0 0 / 5%);
	}
	.panel-warning {
		border-color: #FFEDCA;
		background-color: #FFEDCA;
	}

	.panel-heading {
		border-bottom: 10px solid transparent;
		padding: 0px 0px;
		padding-left: 10px;
		border-top-right-radius: 3px;
		border-top-left-radius: 3px;
	}
	.panel-body {
		padding: 5px 15px 15px 15px;
	}
	.panel-warning > .panel-heading {
		color: #ffffff;
		background-color: #F1B37A;
		border-color: #FFEDCA;
	}
	.panel-title {
		margin-top: 0 !important;
		margin-bottom: 0 !important;
		font-size: 18px !important;
		color: inherit;
	}

	.fa {
		display: inline-block;
		font: normal normal normal 14px/1 FontAwesome;
		font-size: inherit;
		text-rendering: auto;
		-webkit-font-smoothing: antialiased;
		-moz-osx-font-smoothing: grayscale;
	}

	.scroll_to_top {
		position: sticky;
		float: right;
		top: -150px;
		margin-top: -50px;
		margin-right: 25px;
		border-radius: 50%;
		background: url("data:image/svg+xml,%3Csvg%20t%3D%221678171580860%22%20class%3D%22icon%22%20viewBox%3D%220%200%201024%201024%22%20version%3D%221.1%22%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20p-id%3D%221059%22%20width%3D%22200%22%20height%3D%22200%22%3E%3Cpath%20d%3D%22M540.928%20309.504l-30.165333-30.20799999-415.957334%20415.82933299a42.837333%2042.837333%200%200%200-1e-8%2060.288%2042.538667%2042.538667%200%200%200%2060.33066701%200.042667l355.541333-355.413333%20355.242667%20355.413333a42.496%2042.496%200%200%200%2060.288%200%2042.837333%2042.837333%200%200%200%200.085333-60.33066699l-383.701333-383.87200002-1.706667-1.74933299z%22%20fill%3D%22%233D3D3D%22%20p-id%3D%221060%22%3E%3C%2Fpath%3E%3C%2Fsvg%3E") center no-repeat rgb(255,255,204);
		background-size: 50%;
		width: 45px;
		height: 45px;
		transform: translateY(calc(100vh + 50px));
	}


	.scroll_to_top:hover {
		background-color: #efefb8;
	}

	:root {
		--color-menu-bg: #fff;
		--font-color-mi: #000;
		--font-color-mi-hover: #3f51b5;
		--color-bg-mi-hover: #ececec;
		--border-radius-mi: 2px;
		--transition-menu-time: 0.2s;
		--color-line-bg: #d3d3d3;
	}

	.main-content {
		background-color: #e7e7e7;
		min-height: 100vh;
		overflow: hidden;
	}


	.content-box {
		height: 100%;
		overflow: auto;
		padding-left: 35px;
		text-overflow: ellipsis;
	}

	.menu-box {
		height: 100%;
		overflow: auto;
		float: left;
		letter-spacing: 0.5px;
		font-weight: 600;
		position: relative;
		width: fit-content;
		min-height: 100vh;
		padding: 6px 12px;
		box-sizing: border-box;
		background-color: var(--color-menu-bg);
	}

	.menu-box input[type='checkbox'] {
		display: none;
	}

	.menu-box>label {
		position: absolute;
		top: 48%;
		right: 0;
		transform: translateX(50%);
		width: 20px;
		height: 20px;
		border-radius: 20px;
		box-shadow: 0px 0px 4px 0px #000;
		background-color: var(--color-menu-bg);
		color: var(--font-color-mi);
		display: flex;
		justify-content: center;
		align-items: center;
		overflow: hidden;
	}

	.menu-box>label>i {
		font-weight: 900;
		text-indent: -3px;
		font-size: 20px;
		transition: transform var(--transition-menu-time);
		transform: rotate(90deg);
	}

	.menu-box>label:hover {
		box-shadow: 0px 0px 2px 0px #000;
		color: var(--font-color-mi-hover);
	}

	.menu-box>input#menu-btn:checked+label>i {
		margin-left: 4px;
		transform: rotate(270deg);
	}

	.menu {
		width: 220;
		min-height: 100%;
		cursor: pointer;
		overflow: hidden;
		transition: width var(--transition-menu-time);
		color: var(--font-color-mi);
	}

	.menu-box>input#menu-btn:checked~.menu {
		width: 0;
	}

	.menu-title {
		text-align: center;
		margin: 10px 0;
		font-size: 25px;
	}

	.menu-item>label{
		position: relative;
		width: 100%;
		height: 50px;
		border-radius: var(--border-radius-mi);
		display: flex;
		align-items: center;
	}

	.menu-item>label:hover {
		color: var(--font-color-mi-hover);
	}

	.menu-item>label>i:first-child {
		flex: none;
		margin-right: 6px;
		font-size: 24px;
	}

	.menu-item>label>span {
		flex: 1;
	}

	.menu-item>label>i:last-child {
		flex: none;
		font-size: 20px;
		font-weight: 900;
		transform: rotate(0deg);
		transition: transform var(--transition-menu-time);
	}

	.menu-item>input:checked+label>i:last-child {
		transform: rotate(180deg);
	}

	.menu-content {
		height: 0;
		padding-left: 17px;
		overflow: hidden;
		transition: height var(--transition-menu-time);
		display: flex;
		flex-wrap: wrap;
		background-color: var(--color-menu-bg);
	}

	.menu-content>span {
		width: 100%;
		text-indent: 20px;
		line-height: 40px;
		border-radius: var(--border-radius-mi);
	}

	.menu-content>span:hover {
		background-color: var(--color-bg-mi-hover);
		color: var(--font-color-mi-hover);
	}

	.one-level-span {
		font-size: 20px;
		color:  rgb(247, 122, 11);
	}



	.menu_href {
		text-decoration: none;
		color: #000;
		font-size: 15;
		display: block;
	}

	.menu_href:link {
		text-decoration: none;
		color: #000;
	}

	.menu_href:visited {
		text-decoration: none;
		color: #000;
	}

	.menu_href:hover {
		text-decoration: none;
		color: var(--font-color-mi-hover);
	}
	.menu_href:active {
		text-decoration: none;
		color: #000;
	}
	.icon-suggestion {
		width: 20px;
		height: 20px;
		background-size: 100%;
		background-position: center top;
		background-repeat: no-repeat;
		float: left;
		margin-right: 3px;
		background-image: url('data:image/svg+xml,%3Csvg%20t%3D%221678157596202%22%20class%3D%22icon%22%20viewBox%3D%220%200%201024%201024%22%20version%3D%221.1%22%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20p-id%3D%22942%22%20width%3D%22200%22%20height%3D%22200%22%3E%3Cpath%20d%3D%22M184%20342.4h161.5V598H184c-13.5%200-24.4-10.9-24.4-24.4V366.8c0-13.5%2011-24.4%2024.4-24.4z%22%20fill%3D%22%23F4CE26%22%20p-id%3D%22943%22%3E%3C%2Fpath%3E%3Cpath%20d%3D%22M369.9%20622.4H184c-26.9%200-48.8-21.9-48.8-48.8V366.8c0-26.9%2021.9-48.8%2048.8-48.8h185.9v304.4zM184%20366.8v206.8h137.1V366.8H184z%22%20fill%3D%22%23333333%22%20p-id%3D%22944%22%3E%3C%2Fpath%3E%3Cpath%20d%3D%22M692.9%20388.9h-68.6v185.9h68.6c13.5%200%2024.4-10.9%2024.4-24.4V413.3c0-13.5-10.9-24.4-24.4-24.4z%22%20fill%3D%22%23F4CE26%22%20p-id%3D%22945%22%3E%3C%2Fpath%3E%3Cpath%20d%3D%22M692.9%20599.2h-93V364.5h93c26.9%200%2048.8%2021.9%2048.8%2048.8v137.1c0%2026.9-21.8%2048.8-48.8%2048.8z%20m-44.1-48.8H693V413.3h-44.2v137.1zM810.3%20458.6h46.5c12.8%200%2023.2%2010.4%2023.2%2023.2%200%2012.8-10.4%2023.2-23.2%2023.2h-46.5c-12.8%200-23.2-10.4-23.2-23.2%200-12.8%2010.4-23.2%2023.2-23.2zM825%20577.9l40.2%2023.2c11.1%206.4%2014.9%2020.6%208.5%2031.7-6.4%2011.1-20.6%2014.9-31.7%208.5l-40.2-23.2c-11.1-6.4-14.9-20.6-8.5-31.7%206.4-11.1%2020.6-14.9%2031.7-8.5zM801.8%20345.5l40.2-23.2c11.1-6.4%2025.3-2.6%2031.7%208.5%206.4%2011.1%202.6%2025.3-8.5%2031.7L825%20385.7c-11.1%206.4-25.3%202.6-31.7-8.5-6.4-11.1-2.6-25.3%208.5-31.7z%22%20fill%3D%22%23333333%22%20p-id%3D%22946%22%3E%3C%2Fpath%3E%3Cpath%20d%3D%22M345.5%20339.6l243-129.2c11.9-6.3%2026.7-1.8%2033%2010.1%201.9%203.5%202.9%207.5%202.9%2011.5v497.2c0%2013.5-10.9%2024.4-24.4%2024.4-4.4%200-8.8-1.2-12.6-3.5L345.5%20604.9V339.6z%22%20fill%3D%22%23FFFFFF%22%20p-id%3D%22947%22%3E%3C%2Fpath%3E%3Cpath%20d%3D%22M600%20778c-8.8%200-17.5-2.4-25.1-6.9L321.1%20618.8V324.9L577%20188.8c23.7-12.7%2053.4-3.6%2066%2020.2%203.7%207.1%205.7%2015%205.7%2022.9v497.2c0.1%2027-21.8%2048.9-48.7%2048.9zM369.9%20591.1L600%20729.2V232L369.9%20354.3v236.8z%22%20fill%3D%22%23333333%22%20p-id%3D%22948%22%3E%3C%2Fpath%3E%3Cpath%20d%3D%22M206.1%20609.6h93v138.3c0%2013.5-10.9%2024.4-24.4%2024.4h-44.2c-13.5%200-24.4-10.9-24.4-24.4V609.6z%22%20fill%3D%22%23FFFFFF%22%20p-id%3D%22949%22%3E%3C%2Fpath%3E%3Cpath%20d%3D%22M274.7%20796.7h-44.2c-26.9%200-48.8-21.9-48.8-48.8V585.2h141.8v162.7c0%2026.9-21.9%2048.8-48.8%2048.8zM230.5%20634v113.9h44.2V634h-44.2z%22%20fill%3D%22%23333333%22%20p-id%3D%22950%22%3E%3C%2Fpath%3E%3C%2Fsvg%3E');
	}

	.menu-item-icon {
		background-size: 100%;
		argin-left: 15px;
		background-position: center top;
		background-repeat: no-repeat;
		float: left;
		font-style: normal;
		-webkit-font-smoothing: antialiased;
		-moz-osx-font-smoothing: grayscale;
	}
	.icon-OS-Checklist {
		width: 23px; height: 23px;
		background-image: url("data:image/png;base64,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");
	}

	.icon-DB-Checklist {
		width: 21px; height: 21px;
		background-image: url("data:image/png;base64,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");
	}

	.icon-RISK-Check {
		width: 21px; height: 21px;
		background-image: url("data:image/png;base64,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");
	}


	.icon-menu-down {
		width: 20px; height: 20px;
		background-size: 100%;
		background-position: center top;
		background-repeat: no-repeat;
		float: left;
		margin-right: 10px;
		background-image: url('data:image/svg+xml,%3Csvg%20t%3D%221678433012645%22%20class%3D%22icon%22%20viewBox%3D%220%200%201024%201024%22%20version%3D%221.1%22%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20p-id%3D%221117%22%20width%3D%22200%22%20height%3D%22200%22%3E%3Cpath%20d%3D%22M483.072%20714.496l30.165333%2030.20799999%20415.957334-415.82933299a42.837333%2042.837333%200%200%200%201e-8-60.288%2042.538667%2042.538667%200%200%200-60.33066701-0.042667l-355.541333%20355.413333-355.242667-355.413333a42.496%2042.496%200%200%200-60.288%200%2042.837333%2042.837333%200%200%200-0.085333%2060.33066699l383.701333%20383.87200002%201.706667%201.74933299z%22%20fill%3D%22%233D3D3D%22%20p-id%3D%221118%22%3E%3C%2Fpath%3E%3C%2Fsvg%3E');
	}

	.menu-back {
		width: 14px;
		height: 14px;
		background-size: 100%;
		margin-right: 2px
	}

	.the-headline {
		font:bold 20pt Courier New,Helvetica,sansserif;
		font-weight: 600;
		padding: 15px 0;
		text-align: center;
		display: flex;
		justify-content: space-around;
	}

	/* 复制 */
	.icon-copy {
		width: 20px; height: 20px;
		background-size: 100%;
		background-position: center top;
		background-repeat: no-repeat;
		float: left;
		margin-right: 10px;
		background-image: url('data:image/svg+xml,%3Csvg%20t%3D%221678947012049%22%20class%3D%22icon%22%20viewBox%3D%220%200%201024%201024%22%20version%3D%221.1%22%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20p-id%3D%221000%22%20width%3D%22200%22%20height%3D%22200%22%3E%3Cpath%20d%3D%22M394.666667%20106.666667h448a74.666667%2074.666667%200%200%201%2074.666666%2074.666666v448a74.666667%2074.666667%200%200%201-74.666666%2074.666667H394.666667a74.666667%2074.666667%200%200%201-74.666667-74.666667V181.333333a74.666667%2074.666667%200%200%201%2074.666667-74.666666z%20m0%2064a10.666667%2010.666667%200%200%200-10.666667%2010.666666v448a10.666667%2010.666667%200%200%200%2010.666667%2010.666667h448a10.666667%2010.666667%200%200%200%2010.666666-10.666667V181.333333a10.666667%2010.666667%200%200%200-10.666666-10.666666H394.666667z%20m245.333333%20597.333333a32%2032%200%200%201%2064%200v74.666667a74.666667%2074.666667%200%200%201-74.666667%2074.666666H181.333333a74.666667%2074.666667%200%200%201-74.666666-74.666666V394.666667a74.666667%2074.666667%200%200%201%2074.666666-74.666667h74.666667a32%2032%200%200%201%200%2064h-74.666667a10.666667%2010.666667%200%200%200-10.666666%2010.666667v448a10.666667%2010.666667%200%200%200%2010.666666%2010.666666h448a10.666667%2010.666667%200%200%200%2010.666667-10.666666v-74.666667z%22%20fill%3D%22%23000000%22%20p-id%3D%221001%22%3E%3C%2Fpath%3E%3C%2Fsvg%3E');
		opacity: 0.4;
	}

	.icon-copy:hover, .icon-copy:focus {
		opacity: 1;
	}

	.copied {
		margin:auto;
		position: relative;
		float: right;
		line-height: 24px;
		border-radius: 4px;
		color: #fff;
		cursor: pointer;
	}

	.the-copy {
		float: right;
		display: flex;
	}

	.detail-text-get {
		padding: 5px;
		font-size:12.5px;
		max-width: calc( 100% - 30px);
		width: calc( 100% - 30px);
		max-height:85vh;
		overflow:auto
	}
	#detail-text-copy-transfer {
	position: absolute;
	top: 0;
	left: 0;
	opacity: 0;
	z-index: -10;
	}


	/* 复制 dialog */
	.copy-hint {
		position: fixed;
		top: 25%;
		left: 50%;
		z-index: 99;
		width: 77px;
		min-height: 25px;
		padding: 22px;
		text-align: center;
		border-radius: 5px;
		box-shadow: 0 3px 10px rgba(0,0,0,.3);
	}
	.copy-hint span {
		display: inline-block;
		line-height: 24px;
		vertical-align: middle;
		overflow: hidden;
		word-wrap: break-word;
		word-break: break-all;
		font-size: 18px;
		color: #ffffff;
	}
	.copy-hint::after {
		content: "";
		display: inline-block;
		height: 48px;
		vertical-align: middle;
	}

	.copy-suc {
		display:none;
		background-color: rgb(84 84 84 / 95%);
	}
	@-webkit-keyframes copy-success {
		0% {
			width:0
		}
		100% {
			width:10px
		}
	}

	.detail_text_header{
		white-space: pre-wrap;
		font-size:13px;
	}
	.gotodisk {
		text-decoration: none;
		font-weight: bold;
		color: #F17B15;
	}
	.gotodisk:hover {
		color: #ff7600;
	}
	</style>


	<script type="text/javascript">
	window.onload = function () {
		var content = document.getElementById("foldtable");
		content.onclick = function() { onTableClick() };

		function onTableClick(){
			var normal_list = document.getElementsByClassName("NORMAL");
			if (normal_list[0].style.display == "" ||  normal_list[0].style.display == "none") {
				for(var i=0; i < normal_list.length; i++){
					normal_list[i].style.display = "table-row";
					content.innerHTML = "<a href='#the_top' class='table_foldbtn'>折叠</a>";
				}
			} else if (normal_list[0].style.display == "table-row"){
				for(var i=0; i < normal_list.length; i++){
					normal_list[i].style.display = "none";
					content.innerHTML = "展开";
				}
			}
		}
	}




	function copyText(text_id, textarea_id) {
		var text = document.getElementById(text_id).innerText;
		var input = document.getElementById(textarea_id);
		input.value = text;
		input.select();
		document.execCommand("copy");

		var obj = document.getElementById("copy-success");
		obj.style.display = "block";
		setTimeout(function(){
			obj.style.display = "none";
		},500);
	}

	function changeLink(aim) {
		var newUrl = aim;
		document.getElementById("backLink").href = newUrl;
	}



	</script>

	</head>
	<body>' >$file_output
}

create_a_head() {
	echo -e "
	<head>
	<style>
	.menu-item>input#menu-OS-Checklist:checked~.menu-content {
		height: calc("${#os_dict[@]}" * 40px);
	}

	.menu-item>input#menu-DB-Checklist:checked~.menu-content {
		height: calc("${#db_dict[@]}" * 40px);
	}

	.menu-item>input#menu-RISK-Check:checked~.menu-content {
		height: calc("${#risk_dict[@]}" * 40px);
	}
	</style>
	</head>">>$file_output
}


create_a_menu_head() {
	# <label for="menu-btn"><i class="icon-menu-down menu-back"></i></label>
	echo -e '
	<div class="main-content">
	<div class="menu-box">
	<input type="checkbox" id="menu-btn">

	<div class="menu">
	<div class="menu-title">Vastbase G100</div>' >>$file_output
}

create_a_menu_end() {
	# main-content 结束
	# menu-box 结束
	echo -e "
	</div>
	</div>">>$file_output
}

create_one_level_menu_item() {
	db_or_os=`echo $1 | sed s/[[:space:]]/-/g`
	echo -e "
	<div class="menu-item">
	<input type="checkbox" id="menu-$db_or_os">
	<label for="menu-$db_or_os">
	<i class='icon-$db_or_os menu-item-icon'></i>
	<span class="one-level-span">$1</span>
	<i class="icon-menu-down menu-item-last"></i>
	</label>
	<div class="menu-content">
	" >>$file_output
}

create_two_level_menu_item() {
	echo -e "<span><a href='#$1' class='menu_href'>$2</a></span>">>$file_output
}

create_one_level_menu_item_end() {
	echo -e '</div></div>'>>$file_output
}

create_a_content_box() {
	echo -e '<main class="content-box"><div id="the_top"></div>'>>$file_output
}

create_main_content_end() {
	echo -e "</main></div>" >>$file_output
}


create_html_end(){
	echo -e "</body></html>" >>$file_output
}

create_a_headline() {
	echo -e "
	<div class='the-headline' style='font-size: 38px;'>Vastbase G100 巡检报告</div>
	<div class='the-headline' style='font-size: 18px;'>巡检时间: `date "+%Y-%m-%d %H:%M:%S"`</div>">>$file_output
}

create_html_head2(){
	html_head2_content=`echo "$1" | sed s/[[:space:]]/-/g`
	echo -e "<h2 id="$html_head2_content">$1</h2>">>$file_output
}

create_html_head3(){
	echo -e "<h3 id="$1">$2</h3>">>$file_output
}

create_html_section(){
	echo -e "<section id="$1"></section>">>$file_output
}

create_table_head(){
	echo -e "<table border="1" id="$1">">>$file_output
}

create_table_head_2(){
	echo -e "<table style='width: 94%' border="1" id="$1">">>$file_output
}

create_div_head(){
	echo -e "<div width="94%" id="$2">"
}

create_table_end(){
	echo -e "</table></br>">>$file_output
}
create_table_end_no_br(){
	echo -e "</table>">>$file_output
}

create_div_end(){
	echo -e "</div></br>"
}

create_td(){
	td_str=`echo $1 | awk 'BEGIN{FS="|"}''{i=1; while(i<=NF) {print "<td>"$i"</td>";i++}}'`
}

create_two_td(){
	td_str='<td>'"$1"'</td><td><div class="detail_text_header">'"$2"'</div></td>'
}

create_five_td(){
	td_str="<td width="25px" style='text-align: center'>"$1"</td><td width="60px" style='text-align: center'>$2</td><td width="90px" style='text-align: center'>"$3"</td><td width="280px">"$4"</td><td style='text-align: center'>"$5"</td>"
}

create_five_th(){
	td_str="<th style='background: #F88825'>"$1"</th><th style='background: #F88825'>"$2"</th><th style='background: #F88825'>"$3"</th><th style='background: #F88825'>"$4"</th><th style='background: #F88825'>"$5"</th>"
}

create_td_red(){
	td_str=`echo $1 | awk 'BEGIN{FS="|"}''{i=1; while(i<=NF) {print "<td><font color='#c70303'><b>"$i"</b></font></td>";i++}}'`
}

# create_td_view(){
create_href(){
	echo -e "<a href='#$1'>View</a>"
}
create_th(){
	th_str=`echo $1|awk 'BEGIN{FS="|"}''{i=1; while(i<=NF) {print "<th>"$i"</th>";i++}}'`
}

create_tr1(){
	create_td "$1"
	echo -e "<tr>$td_str</tr>" >>$file_output
}


create_tr2(){
	create_two_td "$1" "$2"
	echo -e "<tr>$td_str</tr>" >>$file_output
}

# create_special_tr2() {
#   echo -e "<tr>"<td>"$1"</td><td>"$2"</td>"</tr>" >>$file_output
# }

create_tr3_h(){
	create_five_th "$1" "$2" "$3" "$4" "$5"
	echo -e "<tr style='height: 28px'>$td_str</tr>" >>$file_output
}

create_tr5(){
	create_five_td "$1" "$2" "$3" "$4" "$(create_href "$5")"
	echo -e "<tr class="$2">$td_str</tr>" >>$file_output
}

create_tr5_color(){
	if [[ "$2" = "FATAL" ]]; then
		create_five_td "$1" "<div style='color: red;font-weight: bold'>$2</div>" "$3" "$4" "$(create_href "$5")"
	elif [[ "$2" = "ERROR" ]]; then
		create_five_td "$1" "<div style='color: orange;font-weight: bold'>$2</div>" "$3" "$4" "$(create_href "$5")"
	elif [[ "$2" = "WARNING" ]]; then
		create_five_td "$1" "<div style='color: #ffce00'>$2</div>" "$3" "$4" "$(create_href "$5")"
	elif [[ "$2" = "UNKOWN" ]]; then
		create_five_td "$1" "<div style='color: grey'>$2</div>" "$3" "$4" "$(create_href "$5")"
	else
		create_five_td "$1" "<div style='color: green'>$2</div>" "$3" "$4" "$(create_href "$5")"
	fi
	echo -e "<tr class="$2">$td_str</tr>" >>$file_output
}

create_td_red(){
	create_five_td "$1"
	echo -e "<tr class="$2">$td_str</tr>" >>$file_output
}

create_tr_h(){
	create_th "$1"
	echo -e "<tr>
	$th_str
	</tr>" >>$file_output
}

create_tr_detail() {
	if [ $(wc -l < "$1") -gt 1000 ]; then
		the_detail=$(head -n 1000 "$1"; echo "...以下略")
	else
		the_detail=$(cat "$1")
	fi

	#   the_detail=`cat $1 | head -n 1000`
	#   if [ `echo "$the_detail" | wc -l` -gt 10 ];then
	#     detail_btn_display='inline'
	#   else
	#     detail_btn_display='none'
	#   fi
	echo -e "<tr><td><div class='detail_wrapper'>
	<input type='checkbox' class='detail_exp' id='detail_exp_$2'>
	<div class='detail_text'><button title='Copy' class='icon-copy copied' type="button" onclick=""'"'copyText(''"'"detail-text-get-$2"'"'',''"'"detail-text-copy-transfer"'"'')'"'"'>'"<textarea id="detail-text-copy-transfer"></textarea><div class='copy-hint copy-suc' id='copy-success'><span rel="con">复制成功</span></div></button><div id='detail-text-get-$2' class='detail-text-get'>$the_detail</div></div>
	</div></td></tr>">>$file_output
}
# 建议
create_tr_suggest() {
	echo -e "<tr><td><div class='suggest'>"$1"</div></td></tr>">>$file_output
}
create_suggestion() {
	echo -e "
	<div class='panel panel-warning'>
	<div class='panel-heading'>
	<h5 class='panel-title' id="$1-suggestion">
	<div class='icon-suggestion'></div>
	Suggestion
	</h5>
	</div>
	<div class='panel-body'>
	`echo -e "$2"`
	</div>
	</div></br>">>$file_output
}

create_a_top(){
	echo -e "<hr><a href='#'>Top</a>" >>$file_output
}

create_a_hr() {
	echo -e "<hr style='opacity: 66%'>" >>$file_output
}

create_scroll_to_top() {
	echo -e "<a href="#db_server" class="scroll_to_top"></a>">>$file_output
}


##>>>>>>>>>>>>>>>>>创建html
create_html_css
create_a_head
# create_scroll_to_top

# 左侧菜单栏
create_a_menu_head
# OS
create_one_level_menu_item "OS CHECKLIST"
for key in ${os_arr[*]}
do
	create_two_level_menu_item "$key" "${os_dict[$key]}"
done
create_one_level_menu_item_end

# DB
create_one_level_menu_item "DB CHECKLIST"
for key in ${db_arr[*]}
do
	create_two_level_menu_item "$key" "${db_dict[$key]}"
done
create_one_level_menu_item_end


if [[ "${risk_enable}" == "true" ]]; then
	# 高风险项
	create_one_level_menu_item "RISK CHECK"
	for key in ${risk_arr[*]}
	do
		create_two_level_menu_item "$key" "${risk_dict[$key]}"
	done
	create_one_level_menu_item_end
fi


create_a_menu_end


create_a_content_box
create_a_headline
create_scroll_to_top


####第一个章节
create_html_head2 "巡检环境基本信息"
create_table_head "importance_info"
#for tr
create_tr2 "OS HOSTNAME" "$myhostname"
create_tr2 "OS VERSION" "$OS_INFO"
create_tr2 "CPU INFO" "$CPU_INFO"
create_tr2 "IP ADDRESS" "$myip"
create_tr2 "DB CLUSTER" "$is_cluster"
create_tr2 "DB VERSION" "v${actual_version} Build ${build_version} PSU ${patch_version} commit ${commit_version}"
create_tr2 "OS LAST RESTART" "$restart_time"
create_tr2 "DB LAST RESTART" "$db_start_time_detail"
create_tr2 "OS USER EXPIRE TIME" "$os_dbuser_expire"

create_table_end

#### 第二个章节
create_html_head2 "巡检结果列表"
echo -e "<div id='db_server' style='transition: height 0.2s;'>">>$file_output
create_table_head "result_info"
create_tr3_h "Number" "Status" "Type" "Message" "Details"
create_db_server_info ${FATAL_LIST[*]} "FATAL"
create_db_server_info ${ERROR_LIST[*]} "ERROR"
create_db_server_info ${WARNING_LIST[*]} "WARNING"
create_db_server_info ${UNKOWN_LIST[*]} "UNKOWN"
create_db_server_info ${NORMAL_LIST[*]} "NORMAL"
create_table_end_no_br
echo -e "<div id='foldtable' class='foldbtn'>展开</div>">>$file_output
echo -e "</div></br>">>$file_output


#### 第三个章节
create_html_head2 "操作系统巡检项详情"
for key in ${os_arr[*]}
do
	#create_a_hr
	create_html_head3 "$key" "${os_dict[$key]}" # 巡检项标题
	create_table_head_2 # 创建表头
	detail_file_name="$result_dir/$key""_detail"
	create_tr_detail "$detail_file_name" "$key"
	# create_tr_suggest "${os_suggestion[$key]}"
	create_table_end
	create_suggestion "$key" "${os_suggestion[$key]}"
done

create_html_head2 "数据库巡检项详情"
for key in ${db_arr[*]}
do
	#create_a_hr
	create_html_head3 "$key" "${db_dict[$key]}" # 巡检项标题
	create_table_head_2 # 创建表头
	detail_file_name="$result_dir/$key""_detail"
	create_tr_detail "$detail_file_name" "$key"
	# create_tr_suggest "${db_suggestion[$key]}"
	create_table_end
	create_suggestion "$key" "${db_suggestion[$key]}"
done

if [[ "${risk_enable}" == "true" ]]; then
	create_html_head2 "高风险项巡检项详情"
	for key in ${risk_arr[*]}
	do
		#create_a_hr
		create_html_head3 "$key" "${risk_dict[$key]}" # 巡检项标题
		create_table_head_2 # 创建表头
		detail_file_name="$result_dir/$key""_detail"
		create_tr_detail "$detail_file_name" "$key"
		# create_tr_suggest "${db_suggestion[$key]}"
		create_table_end
		create_suggestion "$key" "${risk_suggestion[$key]}"
	done
fi


create_main_content_end
create_html_end

echo -e "\033[93m 巡检结果文件为:$file_output ${NC}"

