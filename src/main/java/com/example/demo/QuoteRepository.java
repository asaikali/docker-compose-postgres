package com.example.demo;

import java.util.List;
import java.util.Optional;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class QuoteRepository {

    private final JdbcClient jdbcClient;

    public QuoteRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public List<Quote> findAll() {
        return jdbcClient.sql("SELECT id, quote, author FROM quotes ORDER BY id")
                .query(Quote.class)
                .list();
    }

    public Optional<Quote> findById(Integer id) {
        return jdbcClient.sql("SELECT id, quote, author FROM quotes WHERE id = :id")
                .param("id", id)
                .query(Quote.class)
                .optional();
    }

    public Quote findRandomQuote() {
        return jdbcClient.sql("SELECT id, quote, author FROM quotes ORDER BY RANDOM() LIMIT 1")
                .query(Quote.class)
                .optional()
                .orElse(null);
    }
}
