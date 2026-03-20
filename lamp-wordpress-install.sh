#!/bin/bash

set -e

echo "=============================="
echo " LAMP + WordPress Auto Install"
echo "=============================="

# -----------------------------
# Ask Domain
# -----------------------------
read -p "Enter your domain name (example.com): " DOMAIN

if [ -z "$DOMAIN" ]; then
  echo "Domain cannot be empty!"
  exit 1
fi

# -----------------------------
# Generate DB credentials
# -----------------------------
DB_NAME="wp_$(openssl rand -hex 3)"
DB_PASS=$(openssl rand -base64 18)
DB_USER="root"

echo "Generated Database:"
echo "DB Name: $DB_NAME"

# -----------------------------
# Update System
# -----------------------------
export DEBIAN_FRONTEND=noninteractive

apt update -y
apt upgrade -y \
  -o Dpkg::Options::="--force-confdef" \
  -o Dpkg::Options::="--force-confold"

# -----------------------------
# Install Packages
# -----------------------------
apt install -y apache2 mysql-server php libapache2-mod-php php-mysql unzip \
certbot python3-certbot-apache wget curl \
php-curl php-mbstring php-xml php-xmlrpc php-gd php-zip php-bcmath php-intl

# -----------------------------
# Apache Config
# -----------------------------
a2enmod rewrite
sed -i 's/AllowOverride None/AllowOverride All/' /etc/apache2/apache2.conf
systemctl restart apache2

# -----------------------------
# Install WordPress
# -----------------------------
cd /var/www/html
rm -rf *

wget https://wordpress.org/latest.tar.gz
tar -xzf latest.tar.gz
mv wordpress/* .
rm -rf wordpress latest.tar.gz

chown -R www-data:www-data /var/www/html
chmod -R 755 /var/www/html

cp wp-config-sample.php wp-config.php

# -----------------------------
# PHP Optimization
# -----------------------------
PHPINI=$(find /etc/php -name php.ini | grep apache2)

sed -i "s/upload_max_filesize = .*/upload_max_filesize = 256M/" $PHPINI
sed -i "s/post_max_size = .*/post_max_size = 256M/" $PHPINI
sed -i "s/max_execution_time = .*/max_execution_time = 300/" $PHPINI
sed -i "s/max_input_time = .*/max_input_time = 300/" $PHPINI
sed -i "s/memory_limit = .*/memory_limit = 512M/" $PHPINI
sed -i "s/file_uploads = .*/file_uploads = On/" $PHPINI

systemctl restart apache2

# -----------------------------
# MySQL Setup (AUTO)
# -----------------------------
echo "Configuring MySQL..."

mysql <<EOF
CREATE DATABASE $DB_NAME;
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '$DB_PASS';
FLUSH PRIVILEGES;
EOF

# -----------------------------
# Configure wp-config.php
# -----------------------------
sed -i "s|database_name_here|$DB_NAME|" /var/www/html/wp-config.php
sed -i "s|username_here|$DB_USER|" /var/www/html/wp-config.php
ESCAPED_DB_PASS=$(printf '%s\n' "$DB_PASS" | sed 's/[&/\]/\\&/g')

sed -i "s|password_here|$ESCAPED_DB_PASS|" /var/www/html/wp-config.php

# -----------------------------
# Apache Virtual Host
# -----------------------------
cat <<EOL > /etc/apache2/sites-available/$DOMAIN.conf
<VirtualHost *:80>
    ServerName $DOMAIN
    ServerAlias www.$DOMAIN
    DocumentRoot /var/www/html

    <Directory /var/www/html>
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog \${APACHE_LOG_DIR}/error.log
    CustomLog \${APACHE_LOG_DIR}/access.log combined
</VirtualHost>
EOL

a2ensite $DOMAIN.conf
a2dissite 000-default.conf
systemctl reload apache2

# -----------------------------
# SSL Install with Retry
# -----------------------------
EMAIL="whois@$DOMAIN"
MAX_RETRY=3
COUNT=1

while [ $COUNT -le $MAX_RETRY ]; do
    echo "Attempting SSL installation (Try $COUNT)..."

    if certbot --apache -n --agree-tos --email $EMAIL -d $DOMAIN -d www.$DOMAIN; then
        echo "SSL Installed Successfully!"
        break
    else
        echo "SSL failed. Retrying in 10 seconds..."
        sleep 10
    fi

    COUNT=$((COUNT+1))
done

certbot renew --dry-run || true

# -----------------------------
# Final Permissions
# -----------------------------
chown -R www-data:www-data /var/www/

systemctl restart apache2

# -----------------------------
# Output Credentials
# -----------------------------
echo "======================================="
echo " INSTALLATION COMPLETE"
echo "======================================="
echo "Domain: https://$DOMAIN"
echo "Database Name: $DB_NAME"
echo "Database User: root"
echo "Database Password: $DB_PASS"
echo "======================================="
