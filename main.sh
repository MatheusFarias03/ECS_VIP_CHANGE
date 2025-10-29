#==============================================================================
# Script Name	: main.sh
# Description	: Bash script to moigrate the NICs from one server to another
# Author	: Matheus Farias de Oliveira Matsumoto
# Created	: 2025-10-23
# Dependencies	: hcloud, jq
# Usage:	: ./main.sh
#============================================================================== 

# NOTE: Fill out the information on the AKSK.txt file, replacing the asterisks 
# (***) with their respective AK and SK. It is also necessary to configure the
# CLI with `hcloud configure set --cli-access-key=$AK --cli-access-key=$SK`.

#==============================================================================

callListServersDetails() {
	hcloud ECS ListServersDetails --cli-region="sa-brazil-1"
}

storeListServersDetails() {
	server_details_list=$(callListServersDetails)
	server_count=$(echo $server_details_list | jq ".servers | length")
}

callListServersInterfaces() {
	hcloud ECS ListServerInterfaces --cli-region="sa-brazil-1" --server_id="$1"
}

callListPorts() {
	hcloud VPC ListPorts/v2 --cli-region="sa-brazil-1"
}

storeListPorts() {
	ports_list=$(callListPorts)
	ports_count=$(echo $ports_list | jq ".ports | length")
}

main() {
	# We have two ECSs (VMs) that works as routers with pfsense.
	ecs_one="ecs-router-1"
	ecs_two="ecs-router-2"

	# Get important data from the ECSs.
	declare -A servers_index
	declare -A servers_id
	declare -A servers_ip
	declare -A servers_status
	declare -A vip_address_pair

	storeListServersDetails

	for ((i=0; i < server_count; i++)); do
		current_server_name=$(echo $server_details_list | jq -r ".servers[$i].name")
		current_server_id=$(echo $server_details_list | jq -r ".servers[$i].id")
		current_server_status=$(echo $server_details_list | jq -r ".servers[$i].status")
		servers_id[$current_server_name]=$current_server_id
		servers_status[$current_server_name]=$current_server_status
		servers_index[$current_server_name]=$i

		# Get the server IPs. A server might have more than one NIC (more than one IP).
		current_server_num_ips=$(echo $server_details_list | jq -r ".servers[$i].addresses | length")
		declare -a current_server_ip
		for ((j=0; j < current_server_num_ips; j++)); do
			current_server_ip[$j]=$(echo $server_details_list | jq -r ".servers[$i].addresses[][$j].addr")
		done
		servers_ip[$current_server_name]=${current_server_ip[@]}

	done

	# Store the information about VIPs: their ID and current `allowed_address_pair`.
	storeListPorts
	for ((i=0; i < ports_count; i++));do
		current_device_owner=$(echo $ports_list | jq -r ".ports[$i].device_owner")
		if [[ $current_device_owner == "neutron:VIP_PORT" ]]; then
			current_vip_id=$(echo $ports_list | jq -r ".ports[$i].id")
			current_vip_pair_count=$(echo $ports_list | jq -r ".ports[$i].allowed_address_pairs | length")
			
			declare -a current_vip_pair_ips

			for ((j=0; j < current_vip_pair_count; j++));do
				current_vip_pair_ips[$j]=$(echo $ports_list | jq -r ".ports[$i].allowed_address_pairs[$j].ip_address")
			done
			vip_address_pair[$current_vip_id]=${current_vip_pair_ips[@]}
		fi
	done


	# Check if one of the two ECSs are down. If one of them are, siwtch the
	# VIP attached to the faulty ECS to the running ECS.
	if [[ ${servers_status[$ecs_one]} != "ACTIVE" && ${servers_status[$ecs_two]} != "ACTIVE" ]]; then
		echo "None of the ECSs are active..."
	fi

	if [[ ${servers_status[$ecs_one]} != "ACTIVE" ]]; then
		echo "The ECS ${ecs_one} is not active." # TODO: check the private IP that the VIP is paired to.
		echo "The associated IPs are: ${servers_ip[$ecs_one]}"
		echo "Going to switch to the IP: ${servers_ip[$ecs_two]}"
		
		for key in "${!vip_address_pair[@]}";do
			if [[ ${vip_address_pair[$key]} == ${servers_ip[$ecs_one]} ]];then
				vip_id=$key
			fi
		done
		hcloud VPC NeutronUpdatePort --port_id="$vip_id" --port.allowed_address_pairs.1.ip_address="${servers_ip[$ecs_two]}" --cli-region="sa-brazil-1"
	
	elif [[ ${servers_status[$ecs_two]} != "ACTIVE" ]]; then
		echo "The ECS ${ecs_two} is not active." # TODO: check the private IP that the VIP is paired to.
		echo "The associated IPs are: ${servers_ip[$ecs_two]}"
		echo "Going to switch to the IP: ${servers_ip[$ecs_one]}"
		
		for key in "${!vip_address_pair[@]}";do
			if [[ ${vip_address_pair[$key]} == ${servers_ip[$ecs_two]} ]];then
				vip_id=$key
			fi
		done
		hcloud VPC NeutronUpdatePort --port_id="$vip_id" --port.allowed_address_pairs.1.ip_address="${servers_ip[$ecs_one]}" --cli-region="sa-brazil-1"

	else
		echo "Both ${ecs_one} and ${ecs_two} are working."
	fi
}

main
