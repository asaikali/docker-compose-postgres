package com.example.demo;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.context.annotation.Import;

@SpringBootTest
@Import(TestDatabaseConfig.class)
class DemoApplicationTests {

	@Autowired
	private QuoteRepository quoteRepository;

	@Test
	void findAllReturnsSeededQuotesInIdOrder() {
		assertThat(quoteRepository.findAll()).extracting(Quote::id).containsExactly(1, 2, 3, 4, 5);
	}

	@Test
	void findByIdMapsQuoteAndAuthor() {
		assertThat(quoteRepository.findById(4))
				.contains(new Quote(4, "Success demands singleness of purpose", "Vincent Lombardi"));
	}

	@Test
	void findByIdReturnsEmptyForMissingQuote() {
		assertThat(quoteRepository.findById(99)).isEmpty();
	}

	@Test
	void randomQuoteIsOneOfTheSeededQuotes() {
		assertThat(quoteRepository.findAll()).contains(quoteRepository.findRandomQuote());
	}
}
