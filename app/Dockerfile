FROM nginx:1.27-alpine
ARG GIT_SHA=dev
COPY index.html /usr/share/nginx/html/index.html
RUN sed -i "s/__VERSION__/${GIT_SHA}/" /usr/share/nginx/html/index.html
EXPOSE 80
