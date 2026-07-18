<?php

declare(strict_types=1);
/**
 * SPDX-FileCopyrightText: 2017 Nextcloud contributors
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

namespace OCA\Polls\Controller;

use OCA\Polls\Exceptions\InsufficientAttributesException;
use OCA\Polls\Service\OptionService;
use OCA\Polls\Service\PollService;
use OCA\Polls\Service\VoteService;
use OCP\AppFramework\Http\Attribute\FrontpageRoute;
use OCP\AppFramework\Http\Attribute\NoAdminRequired;
use OCP\AppFramework\Http\Attribute\NoCSRFRequired;
use OCP\AppFramework\Http\Attribute\OpenAPI;
use OCP\AppFramework\Http\JSONResponse;
use OCP\IRequest;

/**
 * @psalm-api
 */
class VoteController extends BaseController {
	public function __construct(
		string $appName,
		IRequest $request,
		private VoteService $voteService,
		private PollService $pollService,
		private OptionService $optionService,
	) {
		parent::__construct($appName, $request);
	}

	/**
	 * list votes per poll
	 * @param int $pollId poll id
	 */
	#[NoAdminRequired]
	#[OpenAPI(OpenAPI::SCOPE_IGNORE)]
	#[FrontpageRoute(verb: 'GET', url: '/poll/{pollId}/votes')]
	public function list(int $pollId): JSONResponse {
		return $this->response(fn () => ['votes' => $this->voteService->list($pollId)]);
	}

	/**
	 * set vote answer
	 * @param int $optionId poll id
	 * @param string $setTo Answer string
	 */
	#[NoAdminRequired]
	#[NoCSRFRequired]
	#[OpenAPI(OpenAPI::SCOPE_IGNORE)]
	#[FrontpageRoute(verb: 'PUT', url: '/vote')]
	// #[FrontpageRoute(verb: 'PUT', url: '/vote/{optionId}/set/{setTo}')]
	public function set(int $optionId, string $setTo): JSONResponse {
		return $this->response(function () use ($optionId, $setTo) {
			$option = $this->optionService->get($optionId);
			$vote = $this->voteService->set($optionId, $setTo);
			return [
				'vote' => $vote,
				'options' => $this->optionService->list($option->getPollId()),
				'votes' => $this->voteService->list($option->getPollId())
			];
		});
	}

	/**
	 * Set vote answer for multiple options
	 * @param int[] $optionIds option ids
	 * @param string $setTo Answer string
	 */
	#[NoAdminRequired]
	#[NoCSRFRequired]
	#[OpenAPI(OpenAPI::SCOPE_IGNORE)]
	#[FrontpageRoute(verb: 'PUT', url: '/votes')]
	public function setMultiple(array $optionIds, string $setTo): JSONResponse {
		return $this->response(function () use ($optionIds, $setTo) {
			$optionIds = array_values(array_unique(array_map('intval', $optionIds)));
			if ($optionIds === []) {
				throw new InsufficientAttributesException('No option ids provided');
			}

			$firstOption = $this->optionService->get($optionIds[0]);

			foreach ($optionIds as $optionId) {
				$this->voteService->set($optionId, $setTo);
			}

			return [
				'poll' => $this->pollService->get($firstOption->getPollId()),
				'options' => $this->optionService->list($firstOption->getPollId()),
				'votes' => $this->voteService->list($firstOption->getPollId())
			];
		});
	}

	/**
	 * Remove user from poll
	 * @param int $pollId poll id
	 * @param string $userId User to remove
	 */
	#[NoAdminRequired]
	#[OpenAPI(OpenAPI::SCOPE_IGNORE)]
	#[FrontpageRoute(verb: 'DELETE', url: '/poll/{pollId}/user/{userId}', postfix: 'named')]
	#[FrontpageRoute(verb: 'DELETE', url: '/poll/{pollId}/user', postfix: 'self')]
	public function delete(int $pollId, string $userId = ''): JSONResponse {
		$this->voteService->deleteUserFromPoll($pollId, $userId);
		return $this->response(fn () => [
			'options' => $this->optionService->list($pollId),
			'votes' => $this->voteService->list($pollId)
		]);
	}

	/**
	 * Delete orphaned votes
	 * @param int $pollId poll id
	 * @param string $userId User to delete orphan votes from
	 */
	#[NoAdminRequired]
	#[OpenAPI(OpenAPI::SCOPE_IGNORE)]
	#[FrontpageRoute(verb: 'DELETE', url: '/poll/{pollId}/votes/orphaned')]
	public function deleteOrphaned(int $pollId, string $userId = ''): JSONResponse {
		$this->voteService->deleteUserFromPoll($pollId, $userId, deleteOnlyOrphaned: true);
		return $this->response(fn () => [
			'poll' => $this->pollService->get($pollId),
			'options' => $this->optionService->list($pollId),
			'votes' => $this->voteService->list($pollId)
		]);
	}
}
