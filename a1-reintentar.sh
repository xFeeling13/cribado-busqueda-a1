#!/usr/bin/env bash
set -uo pipefail
ENV_FILE="${A1_ENV:-$HOME/.config/cribado/a1.env}"
[ -f "$ENV_FILE" ] && source "$ENV_FILE"
: "${COMPARTIMENTO:?}" "${ZONA:?}" "${SUBRED:?}" "${IMAGEN:?}" "${CLAVE_SSH:?}"
NOMBRE="${NOMBRE:-cribado-a1}"; OCPUS="${OCPUS:-2}"; MEMORIA="${MEMORIA:-12}"
DISCO_GB="${DISCO_GB:-50}"; ESPERA="${ESPERA:-300}"
DOMINIOS=(FAULT-DOMAIN-1 FAULT-DOMAIN-2 FAULT-DOMAIN-3)
log() { echo "$(date '+%F %T') $*"; }
avisar() { if [ -n "${GITHUB_ACTIONS:-}" ]; then gh issue create --title "$1" --body "$2" >/dev/null 2>&1 || true; else osascript -e "display notification \"$2\" with title \"$1\"" 2>/dev/null || true; fi; }
ya_existe() {
  oci compute instance list --compartment-id "$COMPARTIMENTO" --display-name "$NOMBRE" \
    --query 'data[?"lifecycle-state"!=`TERMINATED` && "lifecycle-state"!=`TERMINATING`].id' \
    --raw-output 2>/dev/null | grep -q 'ocid1.instance'
}
intento=0
while true; do
  if ya_existe; then log "Ya existe $NOMBRE. Termino."; exit 0; fi
  for fd in "${DOMINIOS[@]}"; do
    intento=$((intento + 1)); log "intento $intento en $fd"
    salida=$(oci compute instance launch --compartment-id "$COMPARTIMENTO" \
      --availability-domain "$ZONA" --fault-domain "$fd" --display-name "$NOMBRE" \
      --shape VM.Standard.A1.Flex --shape-config "{\"ocpus\": $OCPUS, \"memoryInGBs\": $MEMORIA}" \
      --subnet-id "$SUBRED" --assign-public-ip true --image-id "$IMAGEN" \
      --boot-volume-size-in-gbs "$DISCO_GB" --ssh-authorized-keys-file "$CLAVE_SSH" 2>&1)
    if echo "$salida" | grep -q '"lifecycle-state"'; then
      log "Listo: A1 creada en $fd."; avisar "Cribado: hay máquina A1" "Oracle creó la A1 gratuita ($fd)."; exit 0
    fi
    if echo "$salida" | grep -qiE 'capacity'; then log "Sin cupo en $fd."
    elif echo "$salida" | grep -qiE 'TooManyRequests|429|timed out|timeout|Connection'; then
      log "Oracle pidió esperar o falló la red; sigo."; sleep 60
      if ya_existe; then log "$NOMBRE sí quedó creada."; avisar "Cribado: hay máquina A1" "Oracle creó la A1."; exit 0; fi
    else
      log "Error distinto a falta de cupo; paro:"; echo "$salida" | tail -n 8
      avisar "Cribado: búsqueda A1 detenida" "Error distinto a falta de cupo. Revisa el log."; exit 1
    fi
    sleep 20
  done
  [ -n "${UNA_VUELTA:-}" ] && { log "Fin de la vuelta."; exit 0; }
  # LIMITE_S: segundos máximos de búsqueda. Se revisa entre vueltas, nunca en medio de un pedido a Oracle.
  if [ -n "${LIMITE_S:-}" ] && [ $((SECONDS + ESPERA)) -ge "$LIMITE_S" ]; then log "Fin del turno tras $intento intentos."; exit 0; fi
  sleep "$ESPERA"
done
