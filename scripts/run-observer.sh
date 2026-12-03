#!/bin/bash
SHARD=metachain
cd ..

TAG_FROM_BINARY=$(cat binaryVersion)
#check if the tag binaryVersion file exits on the github
TAG_EXITS=$(git ls-remote https://github.com/multiversx/mx-chain-go.git "${TAG_FROM_BINARY}")
if [ -z "${TAG_EXITS}" ]; then
      echo "tag from binaryVersion file(${TAG_FROM_BINARY}) does not exit"
      exit 1
fi

# build docker image
export IMAGE_NAME=chain-test
docker image build . -t ${IMAGE_NAME} -f ./docker/Dockerfile
if [ $? -ne 0 ]; then
  echo "image build failed"
  exit 1
fi

## run docker image
PORT=8080
if ! CONTAINER_ID=$(docker run -d -p ${PORT}:8080 ${IMAGE_NAME} --destination-shard-as-observer=${SHARD}); then
    echo "cannot run node image"
    exit 1
fi
export CONTAINER_ID


export ADDRESS_WITH_ROUTE=http://localhost:${PORT}/network/status

#check if 'curl' is installed
if ! command -v curl &> /dev/null; then
    apt install -y curl
fi

#check if 'jq' is installed
if ! command -v jq &> /dev/null; then
    apt install -y jq
fi


check_nonce_grows() {
  FIRST_TIME=0
  PREVIOUS_NONCE=0
  RE='^[0-9]+$'
  while true
  do
    #check if container is running
    if [ -z "$(docker ps -q --filter "id=${CONTAINER_ID}")" ]; then
      echo "node is not running"
      exit 1
    fi

    CURRENT_NONCE=$(curl -s ${ADDRESS_WITH_ROUTE} | jq '.data["status"]["erd_nonce"]')
    #check if the current nonce is number
    if ! [[ ${CURRENT_NONCE} =~ ${RE} ]] ; then
       sleep 4s
       continue
    fi

    if [ "${CURRENT_NONCE}" -gt 0 ]; then
      # check if is first time when current nonce is greater than zero
      if [ "${FIRST_TIME}" -eq 0 ]; then
        FIRST_TIME=1
        PREVIOUS_NONCE=${CURRENT_NONCE}
        sleep 4s
        continue
      fi
      if [ "${CURRENT_NONCE}" -gt "${PREVIOUS_NONCE}" ]; then
        echo "node is syncing... nonce is increasing"
        break
      fi
      PREVIOUS_NONCE=${CURRENT_NONCE}
    fi
    sleep 4s
  done

}
export -f check_nonce_grows

echo "waiting for the observer to sync. streaming container logs."
docker logs --tail 50 --follow "${CONTAINER_ID}" &
LOGS_PID=$!

TIMEOUT_DURATION=10m
PROBE_STATUS=0
timeout "${TIMEOUT_DURATION}" bash -c check_nonce_grows || PROBE_STATUS=$?
kill "${LOGS_PID}" 2>/dev/null || true
wait "${LOGS_PID}" 2>/dev/null || true

STOP_STATUS=0
docker stop "${CONTAINER_ID}" || STOP_STATUS=$?
if [ "${STOP_STATUS}" -ne 0 ]; then
  echo "Failed to stop observer container ${CONTAINER_ID} (exit ${STOP_STATUS})" >&2
fi

if [ "${PROBE_STATUS}" -eq 124 ]; then
  echo "exit with timeout" >&2
fi
if [ "${PROBE_STATUS}" -ne 0 ]; then
  exit "${PROBE_STATUS}"
fi
exit "${STOP_STATUS}"
