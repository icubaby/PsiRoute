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

    local rows=()
    local line
    while IFS= read -r line; do
        [[ -n "${line}" ]] && rows+=("${line}")
    done < "${PSIROUTE_LOCATIONS_DB}"

    local total=${#rows[@]}
    local half=$(( (total + 1) / 2 ))

    echo -e "  ${C4}╭────┬──────┬────────────────┬───────┬─────┬────┬──────┬────────────────┬───────┬─────╮${NC}"
    printf "  ${C4}│${NC} ${BOLD}${C1}%-2s${NC} ${C4}│${NC} ${BOLD}${C1}%-4s${NC} ${C4}│${NC} ${BOLD}${C1}%-14s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-3s${NC} ${C4}│${NC} ${BOLD}${C1}%-2s${NC} ${C4}│${NC} ${BOLD}${C1}%-4s${NC} ${C4}│${NC} ${BOLD}${C1}%-14s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-3s${NC} ${C4}│${NC}\n" \
        "ID" "CODE" "COUNTRY" "PORT" "ST" "ID" "CODE" "COUNTRY" "PORT" "ST"
    echo -e "  ${C4}├────┼──────┼────────────────┼───────┼─────┼────┼──────┼────────────────┼───────┼─────┤${NC}"

    local i
    for (( i=0; i<half; i++ )); do
        local id1 code1 name1 port1 st1="OFF" col1="${GRAY}"
        IFS='|' read -r id1 code1 name1 port1 <<< "${rows[$i]}"
        if [[ "${running_ids}" == *" ${id1} "* ]]; then
            st1="ON"
            col1="${BGREEN}"
        fi

        local r_idx=$(( i + half ))
        if (( r_idx < total )); then
            local id2 code2 name2 port2 st2="OFF" col2="${GRAY}"
            IFS='|' read -r id2 code2 name2 port2 <<< "${rows[$r_idx]}"
            if [[ "${running_ids}" == *" ${id2} "* ]]; then
                st2="ON"
                col2="${BGREEN}"
            fi
            printf "  ${C4}│${NC} ${C6}%-2s${NC} ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-14s${NC} ${C4}│${NC} ${C6}%-5s${NC} ${C4}│${NC} ${col1}%-3s${NC} ${C4}│${NC} ${C6}%-2s${NC} ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-14s${NC} ${C4}│${NC} ${C6}%-5s${NC} ${C4}│${NC} ${col2}%-3s${NC} ${C4}│${NC}\n" \
                "${id1}" "${code1}" "${name1:0:14}" "${port1}" "${st1}" "${id2}" "${code2}" "${name2:0:14}" "${port2}" "${st2}"
        else
            printf "  ${C4}│${NC} ${C6}%-2s${NC} ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-14s${NC} ${C4}│${NC} ${C6}%-5s${NC} ${C4}│${NC} ${col1}%-3s${NC} ${C4}│${NC} %-2s ${C4}│${NC} %-4s ${C4}│${NC} %-14s ${C4}│${NC} %-5s ${C4}│${NC} %-3s ${C4}│${NC}\n" \
                "${id1}" "${code1}" "${name1:0:14}" "${port1}" "${st1}" "" "" "" "" ""
        fi
    done

    echo -e "  ${C4}╰────┴──────┴────────────────┴───────┴─────┴────┴──────┴────────────────┴───────┴─────╯${NC}"
}
