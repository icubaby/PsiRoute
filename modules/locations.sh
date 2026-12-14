#!/usr/bin/env bash

write_default_locations_db() {
    local target="$1"
    cat > "${target}" <<'EOF'
1|DE|Germany|42101
2|NL|Netherlands|42102
3|US|United States|42103
4|GB|United Kingdom|42104
5|FR|France|42105
6|CA|Canada|42106
7|CH|Switzerland|42107
8|SE|Sweden|42108
9|FI|Finland|42109
10|NO|Norway|42110
11|DK|Denmark|42111
12|AT|Austria|42112
13|BE|Belgium|42113
14|IT|Italy|42114
15|ES|Spain|42115
16|PL|Poland|42116
17|CZ|Czechia|42117
18|RO|Romania|42118
19|RS|Serbia|42119
20|IE|Ireland|42120
21|LT|Lithuania|42121
22|JP|Japan|42122
23|SG|Singapore|42123
24|IN|India|42124
25|AU|Australia|42125
26|ID|Indonesia|42126
EOF
}

init_locations_db() {
    if [[ -f "${PSIROUTE_LOCATIONS_DB}" ]]; then
        return 0
    fi
    write_default_locations_db "${PSIROUTE_LOCATIONS_DB}"
}

sync_locations_db() {
    if [[ ! -f "${PSIROUTE_LOCATIONS_DB}" ]]; then
        write_default_locations_db "${PSIROUTE_LOCATIONS_DB}"
        return 0
    fi
    local tmp_def tmp_out
    tmp_def=$(mktemp)
    tmp_out=$(mktemp)
    write_default_locations_db "${tmp_def}"
    local used_ports=" "
    while IFS='|' read -r id code name def_port; do
        [[ -z "${id}" ]] && continue
        local old_port chosen_port
        old_port=$(awk -F'|' -v c="${code}" '$2 == c {print $4; exit}' "${PSIROUTE_LOCATIONS_DB}" 2>/dev/null || true)
        if [[ -n "${old_port}" && "${old_port}" =~ ^[0-9]+$ ]] && (( old_port >= PORT_MIN && old_port <= PORT_MAX )) && [[ "${used_ports}" != *" ${old_port} "* ]]; then
            chosen_port="${old_port}"
        else
            chosen_port="${def_port}"
            while [[ "${used_ports}" == *" ${chosen_port} "* ]]; do
                ((chosen_port++))
            done
        fi
        used_ports+="${chosen_port} "
        echo "${id}|${code}|${name}|${chosen_port}" >> "${tmp_out}"
    done < "${tmp_def}"
    mv -f "${tmp_out}" "${PSIROUTE_LOCATIONS_DB}"
    rm -f "${tmp_def}"
}

get_location_by_id() {
    local id="$1"
    awk -F'|' -v id="${id}" '$1 == id {print; exit}' "${PSIROUTE_LOCATIONS_DB}"
}

get_location_field() {
    local id="$1"
    local field="$2"
    awk -F'|' -v id="${id}" -v f="${field}" '$1 == id {print $f; exit}' "${PSIROUTE_LOCATIONS_DB}"
}

update_location_field() {
    local id="$1"
    local field="$2"
    local new_val="$3"
    local tmp="${PSIROUTE_LOCATIONS_DB}.tmp"
    awk -F'|' -v OFS='|' -v id="${id}" -v f="${field}" -v v="${new_val}" \
        '{if ($1 == id) $f = v; print}' "${PSIROUTE_LOCATIONS_DB}" > "${tmp}"
    mv "${tmp}" "${PSIROUTE_LOCATIONS_DB}"
}

list_locations_compact() {
    local running_ids
    running_ids=" $(get_running_node_ids) "

    printf "  ${BOLD}${C1}%-4s %-6s %-22s %-8s %-8s${NC}\n" \
        "ID" "CODE" "COUNTRY" "PORT" "STATUS"
    echo -e "  ${C4}----------------------------------------------------${NC}"
    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        local status_str="${GRAY}OFF${NC}"
        if [[ "${running_ids}" == *" ${id} "* ]]; then
            status_str="${BGREEN}ON${NC}"
        fi
        printf "  ${C6}%-4s${NC} ${C1}%-6s${NC} %-22s ${C6}%-8s${NC} %-14b\n" \
            "${id}" "${code}" "${name}" "${port}" "${status_str}"
    done < "${PSIROUTE_LOCATIONS_DB}"
}
