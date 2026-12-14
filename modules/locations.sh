#!/usr/bin/env bash

init_locations_db() {
    if [[ -f "${PSIROUTE_LOCATIONS_DB}" ]]; then
        return 0
    fi

    cat > "${PSIROUTE_LOCATIONS_DB}" <<'EOF'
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
16|PT|Portugal|42116
17|PL|Poland|42117
18|CZ|Czechia|42118
19|RO|Romania|42119
20|BG|Bulgaria|42120
21|HU|Hungary|42121
22|SK|Slovakia|42122
23|HR|Croatia|42123
24|RS|Serbia|42124
25|IE|Ireland|42125
26|EE|Estonia|42126
27|LV|Latvia|42127
28|JP|Japan|42128
29|SG|Singapore|42129
30|IN|India|42130
31|AU|Australia|42131
EOF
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
