access_log /var/log/nginx/access.log routeopt;

root /usr/share/nginx/html;
index index.html;

location /assets/ {
    try_files $uri =404;
    add_header Cache-Control "public, max-age=31536000, immutable";
}

location = /index.html {
    add_header Cache-Control "no-cache";
}

location / {
    try_files $uri $uri/ /index.html;
}

location ~ ^/(api|ws|intersections|pilot|health|ready|route|docs|redoc|openapi\.json)(/|$) {
    proxy_pass http://routeopt_api;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $routeopt_connection;
    proxy_read_timeout 75s;
}
