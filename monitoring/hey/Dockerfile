# hey = the load generator. Built from its source, so nothing has to be installed on Windows.
FROM golang:1.23-alpine AS build
RUN CGO_ENABLED=0 go install github.com/rakyll/hey@v0.1.4

FROM scratch
COPY --from=build /go/bin/hey /hey
USER 65534
ENTRYPOINT ["/hey"]
