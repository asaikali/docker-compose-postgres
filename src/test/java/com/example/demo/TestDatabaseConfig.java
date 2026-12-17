package com.example.demo;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.context.annotation.Bean;
import org.testcontainers.postgresql.PostgreSQLContainer;

/** Tests sharing a Spring application context also share its PostgreSQL container. */
@TestConfiguration(proxyBeanMethods = false)
class TestDatabaseConfig {

	@Bean
	@ServiceConnection
	PostgreSQLContainer postgres(@Value("${POSTGRES_IMAGE:pgvector/pgvector:pg19}") String image) {
		return new PostgreSQLContainer(image);
	}
}
